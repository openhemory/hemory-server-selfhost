"""AI-powered conversation splitting from daily SRT.

Reads the full-day SRT, calls LLM via pi-bridge to identify
conversation segments, and persists ai_split.json.
"""

from __future__ import annotations

import hashlib
import json
import logging
from datetime import UTC, datetime
from typing import Any

from hemory_vault.config import VaultConfig
from hemory_vault.core_data.filesystem import (
    StorageBackend,
    timeline_dir_path,
    write_timeline_locked,
)
from hemory_vault.llm.client import PiBridgeClient
from hemory_vault.llm.models import LLMUnavailableError, LLMTimeoutError

logger = logging.getLogger(__name__)


def _srt_file_path(user_id: str, date_str: str) -> str:
    year = date_str[:4]
    mmdd = date_str[5:7] + date_str[8:10]
    return f"{user_id}/timeline/{year}/{mmdd}.srt"


def _ai_split_file_path(user_id: str, date_str: str) -> str:
    year = date_str[:4]
    mmdd = date_str[5:7] + date_str[8:10]
    return f"{user_id}/timeline/{year}/{mmdd}.ai_split.json"


def load_cached_ai_split(
    backend: StorageBackend,
    user_id: str,
    date_str: str,
) -> dict[str, Any] | None:
    """Load cached ai_split.json if SRT hasn't changed since last generation."""
    split_path = _ai_split_file_path(user_id, date_str)
    if not backend.exists(split_path):
        return None

    try:
        cached = json.loads(backend.read_text(split_path))
    except Exception:
        return None

    srt_path = _srt_file_path(user_id, date_str)
    if not backend.exists(srt_path):
        cached["date"] = date_str
        cached["cached"] = True
        return cached

    current_srt = backend.read(srt_path)
    current_hash = hashlib.md5(current_srt).hexdigest()

    # Prefer hash comparison; fall back to size for old cache entries
    cached_hash = cached.get("srt_hash")
    if cached_hash is not None:
        if current_hash != cached_hash:
            return None
    else:
        cached_size = cached.get("srt_size")
        if cached_size is not None and len(current_srt) != cached_size:
            return None

    cached["date"] = date_str
    cached["cached"] = True
    return cached


async def generate_ai_split(
    backend: StorageBackend,
    user_id: str,
    date_str: str,
    config: VaultConfig,
    force: bool = False,
) -> dict[str, Any]:
    """Generate AI conversation split from daily SRT.

    Returns dict with segments list or raises on error.
    """
    srt_path = _srt_file_path(user_id, date_str)
    if not backend.exists(srt_path):
        raise FileNotFoundError(
            f"当天无 SRT 文件 ({date_str})，请先确认已有录音并完成转写。"
            f"可尝试先点击「字幕」按钮生成全天 SRT。"
        )

    if not force:
        cached = load_cached_ai_split(backend, user_id, date_str)
        if cached:
            return cached

    srt_content = backend.read_text(srt_path)
    if not srt_content.strip():
        raise ValueError(f"SRT 文件为空 ({date_str})，无法进行 AI 分段。")

    logger.info(
        "AI split: read SRT for %s/%s, length=%d chars",
        user_id, date_str, len(srt_content),
    )

    client = PiBridgeClient(base_url=config.pi_bridge_url)
    try:
        user_message = (
            f"以下是 {date_str} 的全天对话字幕记录（SRT 格式）。\n"
            f"请根据内容识别出不同的对话/会议/活动段落，输出 JSON。\n\n"
            f"{srt_content}"
        )

        response = await client.complete(
            messages=[{"role": "user", "content": user_message}],
            prompt_id="auto_split_timeline",
            model_tier="cheap_1m",
            temperature=1.0,
            max_tokens=8192,
        )

        logger.info(
            "AI split LLM response: provider=%s model=%s content_len=%d finish_reason=%s",
            response.provider, response.model, len(response.content), response.finish_reason,
        )

        raw_content = response.content.strip()
        if not raw_content:
            raise RuntimeError(
                f"LLM 返回空内容 (provider={response.provider}, model={response.model}, "
                f"finish_reason={response.finish_reason})，请稍后重试。"
            )
        # Extract JSON from possible markdown code fence
        if "```json" in raw_content:
            raw_content = raw_content.split("```json", 1)[1].split("```", 1)[0].strip()
        elif "```" in raw_content:
            raw_content = raw_content.split("```", 1)[1].split("```", 1)[0].strip()

        result = json.loads(raw_content)

        if "segments" not in result:
            if isinstance(result, list):
                result = {"segments": result}
            else:
                raise ValueError("LLM 返回的 JSON 缺少 segments 字段")

        # Validate segment structure
        _VALID_CATEGORIES = {"Meeting", "Media", "Daily", "Fragment"}
        for seg in result["segments"]:
            for key in ("start_time", "end_time", "title", "summary"):
                if key not in seg:
                    raise ValueError(f"分段缺少必要字段: {key}")
            # Auto-compute duration_minutes if missing
            if "duration_minutes" not in seg:
                try:
                    s = seg["start_time"].split(":")
                    e = seg["end_time"].split(":")
                    start_min = int(s[0]) * 60 + int(s[1])
                    end_min = int(e[0]) * 60 + int(e[1])
                    seg["duration_minutes"] = max(end_min - start_min, 1)
                except (ValueError, IndexError):
                    seg["duration_minutes"] = 0
            # Default category and key_topics
            if "category" not in seg or seg["category"] not in _VALID_CATEGORIES:
                seg["category"] = "Daily"
            seg.setdefault("key_topics", [])

    except (LLMUnavailableError, LLMTimeoutError) as e:
        raise RuntimeError(f"LLM 服务不可用: {e}") from e
    except json.JSONDecodeError as e:
        raise ValueError(f"LLM 返回的内容无法解析为 JSON: {e}") from e
    finally:
        await client.close()

    # Persist
    srt_bytes = srt_content.encode("utf-8")
    result["date"] = date_str
    result["generated_at"] = datetime.now(UTC).isoformat()
    result["model"] = response.model
    result["provider"] = response.provider
    result["srt_size"] = len(srt_bytes)
    result["srt_hash"] = hashlib.md5(srt_bytes).hexdigest()

    persist_data = {k: v for k, v in result.items() if k not in ("cached",)}

    try:
        backend.makedirs(timeline_dir_path(user_id, date_str))
        backend.write_text(
            _ai_split_file_path(user_id, date_str),
            json.dumps(persist_data, ensure_ascii=False, indent=2),
        )

        now_iso = datetime.now(UTC).isoformat()

        def _stamp(existing: dict | None) -> dict:
            if existing is None:
                existing = {"date": date_str, "version": 0, "updated_at": None, "segments": []}
            existing["ai_split_generated_at"] = now_iso
            return existing

        write_timeline_locked(backend, user_id, date_str, _stamp)
        logger.info("AI split saved: %s/%s (%d segments)", user_id, date_str, len(result["segments"]))
    except Exception:
        logger.exception("Failed to persist ai_split for %s/%s", user_id, date_str)

    result["cached"] = False
    return result
