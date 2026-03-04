"""Speech density computation from daily SRT files.

Parses a full-day SRT, buckets character counts into fixed-width time
windows, normalises to 0-1 density, and manages on-disk caching.
"""

from __future__ import annotations

import json
import logging
import re
import unicodedata
from datetime import UTC, datetime
from typing import Any

from hemory_vault.core_data.filesystem import (
    StorageBackend,
    read_timeline,
    timeline_dir_path,
    write_timeline_locked,
)
from hemory_vault.core_data.srt_parser import _TIMECODE_LINE_RE, timestamp_to_ms

logger = logging.getLogger(__name__)

BUCKET_MINUTES = 5
_BUCKET_MS = BUCKET_MINUTES * 60 * 1000


def count_effective_chars(text: str) -> int:
    """Count effective characters in *text*.

    - CJK ideographs (Unicode category ``Lo``) count as 1 each.
    - Non-CJK tokens separated by whitespace count as 1 each (word-level).
    - Punctuation and pure whitespace are ignored.
    """
    cleaned = re.sub(r"[\s]+", " ", text).strip()
    if not cleaned:
        return 0

    count = 0
    in_word = False

    for ch in cleaned:
        cat = unicodedata.category(ch)
        if cat.startswith("Lo"):
            if in_word:
                count += 1
                in_word = False
            count += 1
        elif cat.startswith("P") or cat.startswith("S"):
            if in_word:
                count += 1
                in_word = False
        elif ch == " ":
            if in_word:
                count += 1
                in_word = False
        else:
            if cat.startswith("L") or cat.startswith("N"):
                in_word = True

    if in_word:
        count += 1
    return count


def compute_speech_density(
    srt_content: str,
    bucket_minutes: int = BUCKET_MINUTES,
) -> dict[str, Any] | None:
    """Compute speech density from full-day SRT content.

    Returns a dict ready for JSON serialisation, or ``None`` when the SRT
    contains no usable entries.
    """
    bucket_ms = bucket_minutes * 60 * 1000
    buckets: dict[int, int] = {}  # bucket_index -> char_count

    blocks = re.split(r"\n\s*\n", srt_content.strip())
    has_entry = False

    for block in blocks:
        block = block.strip()
        if not block:
            continue
        lines = block.split("\n")
        if len(lines) < 3:
            continue

        tc_match = _TIMECODE_LINE_RE.match(lines[1].strip())
        if not tc_match:
            continue

        try:
            start_ms = timestamp_to_ms(tc_match.group(1))
        except ValueError:
            continue

        text = " ".join(l.strip() for l in lines[2:] if l.strip())
        # Strip speaker label prefix [spk_NN]
        text = re.sub(r"^\[spk_\d+\]\s*", "", text)
        chars = count_effective_chars(text)
        if chars <= 0:
            continue

        has_entry = True
        idx = start_ms // bucket_ms
        buckets[idx] = buckets.get(idx, 0) + chars

    if not has_entry:
        return None

    max_cc = max(buckets.values())
    result_buckets = []
    for idx in sorted(buckets):
        cc = buckets[idx]
        result_buckets.append({
            "minute": idx * bucket_minutes,
            "char_count": cc,
            "density": round(cc / max_cc, 4) if max_cc > 0 else 0.0,
        })

    return {
        "bucket_size_minutes": bucket_minutes,
        "max_char_count": max_cc,
        "buckets": result_buckets,
    }


def _density_file_path(user_id: str, date_str: str) -> str:
    year = date_str[:4]
    mmdd = date_str[5:7] + date_str[8:10]
    return f"{user_id}/timeline/{year}/{mmdd}.density.json"


def _srt_file_path(user_id: str, date_str: str) -> str:
    year = date_str[:4]
    mmdd = date_str[5:7] + date_str[8:10]
    return f"{user_id}/timeline/{year}/{mmdd}.srt"


def load_or_compute_density(
    backend: StorageBackend,
    user_id: str,
    date_str: str,
) -> dict[str, Any] | None:
    """Load cached density or compute from SRT.

    Returns the density dict (with ``date`` field added) or ``None``
    when the daily SRT does not exist or has no content.
    """
    srt_path = _srt_file_path(user_id, date_str)
    if not backend.exists(srt_path):
        return None

    density_path = _density_file_path(user_id, date_str)
    timeline = read_timeline(backend, user_id, date_str)

    srt_gen = (timeline or {}).get("srt_generated_at")
    density_gen = (timeline or {}).get("density_generated_at")
    data_updated = (timeline or {}).get("updated_at")

    # Cache hit? Invalidate if timeline data changed after density was generated.
    if (
        density_gen
        and srt_gen
        and density_gen >= srt_gen
        and (not data_updated or density_gen >= data_updated)
        and backend.exists(density_path)
    ):
        try:
            cached = json.loads(backend.read_text(density_path))
            cached["date"] = date_str
            return cached
        except Exception:
            pass  # fall through to recompute

    # Compute
    srt_content = backend.read_text(srt_path)
    result = compute_speech_density(srt_content)
    if result is None:
        return None

    result["date"] = date_str

    # Persist
    try:
        backend.makedirs(timeline_dir_path(user_id, date_str))
        # Write density JSON (without the transient "date" key)
        persist = {k: v for k, v in result.items() if k != "date"}
        backend.write_text(density_path, json.dumps(persist, ensure_ascii=False))

        now_iso = datetime.now(UTC).isoformat()

        def _stamp(existing: dict | None) -> dict:
            if existing is None:
                existing = {"date": date_str, "version": 0, "updated_at": None, "segments": []}
            existing["density_generated_at"] = now_iso
            return existing

        write_timeline_locked(backend, user_id, date_str, _stamp)
        logger.info("Density saved: %s (density_generated_at=%s)", density_path, now_iso)
    except Exception:
        logger.exception("Failed to persist density for %s/%s", user_id, date_str)

    return result
