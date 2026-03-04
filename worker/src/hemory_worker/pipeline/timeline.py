"""Timeline enhancement integration for Worker.

After transcription submission, extracts enhancement data from SRT
and submits it to Vault's internal timeline enhance API.
"""

from __future__ import annotations

import logging
import re
from typing import Optional

import httpx

logger = logging.getLogger(__name__)

# SRT timestamp pattern: HH:MM:SS,mmm
_SRT_TS_PATTERN = re.compile(r"(\d{2}):(\d{2}):(\d{2}),(\d{3})")


def _parse_srt_timestamp_ms(ts: str) -> int:
    """Parse SRT timestamp to milliseconds."""
    m = _SRT_TS_PATTERN.match(ts)
    if not m:
        return 0
    h, mi, s, ms = int(m.group(1)), int(m.group(2)), int(m.group(3)), int(m.group(4))
    return h * 3600000 + mi * 60000 + s * 1000 + ms


def extract_enhancement_data(srt_content: str) -> dict:
    """Extract timeline enhancement data from SRT content.

    Computes effective duration, silence ratio, and speaker info.

    Args:
        srt_content: Raw SRT content with [spk_NN] labels.

    Returns:
        Dict with effective_duration_ms, silence_ratio, speaker_count, speakers.
    """
    lines = srt_content.strip().split("\n")
    effective_ms = 0
    first_start_ms: Optional[int] = None
    last_end_ms: Optional[int] = None
    speaker_labels: set[str] = set()

    for line in lines:
        line = line.strip()
        if " --> " in line:
            parts = line.split(" --> ")
            if len(parts) == 2:
                start_ms = _parse_srt_timestamp_ms(parts[0].strip())
                end_ms = _parse_srt_timestamp_ms(parts[1].strip())
                block_duration = end_ms - start_ms
                if block_duration > 0:
                    effective_ms += block_duration
                if first_start_ms is None:
                    first_start_ms = start_ms
                last_end_ms = end_ms
        elif line.startswith("[spk_"):
            # Extract speaker label
            bracket_end = line.find("]")
            if bracket_end > 0:
                speaker_labels.add(line[1:bracket_end])

    # Calculate silence ratio
    silence_ratio = 0.0
    if first_start_ms is not None and last_end_ms is not None:
        total_span = last_end_ms - first_start_ms
        if total_span > 0:
            silence_ratio = round(1.0 - (effective_ms / total_span), 4)
            silence_ratio = max(0.0, min(1.0, silence_ratio))

    speakers = sorted(speaker_labels)

    return {
        "effective_duration_ms": effective_ms,
        "silence_ratio": silence_ratio,
        "speaker_count": len(speakers),
        "speakers": speakers,
    }


async def submit_timeline_enhancement(
    vault_url: str,
    headers: dict[str, str],
    user_id: str,
    base_name: str,
    conv_id: str,
    srt_content: str,
) -> bool:
    """Extract enhancement data from SRT and submit to Vault.

    This is a non-blocking operation — failure is logged but does not
    raise exceptions to avoid disrupting the main processing pipeline.

    Args:
        vault_url: Vault base URL.
        headers: HTTP headers (auth).
        user_id: User identifier.
        base_name: Audio session identifier.
        conv_id: Conversation ID.
        srt_content: Raw SRT content.

    Returns:
        True if enhancement was submitted successfully.
    """
    try:
        data = extract_enhancement_data(srt_content)

        payload = {
            "user_id": user_id,
            "base_name": base_name,
            "conv_id": conv_id,
            **data,
        }

        async with httpx.AsyncClient(
            timeout=httpx.Timeout(15.0),
            trust_env=False,
        ) as client:
            resp = await client.post(
                f"{vault_url}/internal/timeline/enhance",
                json=payload,
                headers=headers,
            )

        if resp.status_code == 200:
            logger.info(f"Timeline enhancement submitted for {base_name}")
            return True
        elif resp.status_code == 404:
            logger.warning(f"Timeline segment not found for {base_name}, skipping enhancement")
            return False
        else:
            logger.warning(
                f"Timeline enhancement failed for {base_name}: "
                f"status={resp.status_code}, body={resp.text}"
            )
            return False

    except Exception as e:
        logger.warning(f"Timeline enhancement failed for {base_name}: {e}")
        return False
