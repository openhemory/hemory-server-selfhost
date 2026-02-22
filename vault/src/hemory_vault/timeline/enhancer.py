"""Timeline enhancement logic."""

from __future__ import annotations

import logging
import re
from typing import Any, Optional

from hemory_vault.core_data.filesystem import StorageBackend
from hemory_vault.timeline.generator import upsert_timeline_segment
from hemory_vault.timeline.models import SegmentStatus, TimelineSegment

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


def compute_effective_duration_from_srt(srt_content: str) -> tuple[int, float]:
    """Compute effective duration and silence ratio from SRT content.

    Effective duration = sum of all subtitle block durations.
    Silence ratio = 1 - (effective_duration / total_span).

    Args:
        srt_content: Raw SRT content.

    Returns:
        Tuple of (effective_duration_ms, silence_ratio).
        silence_ratio is 0.0 if total span is 0.
    """
    lines = srt_content.strip().split("\n")
    effective_ms = 0
    first_start_ms: Optional[int] = None
    last_end_ms: Optional[int] = None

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

    if first_start_ms is None or last_end_ms is None:
        return 0, 0.0

    total_span = last_end_ms - first_start_ms
    if total_span <= 0:
        return effective_ms, 0.0

    silence_ratio = round(1.0 - (effective_ms / total_span), 4)
    silence_ratio = max(0.0, min(1.0, silence_ratio))
    return effective_ms, silence_ratio


def read_speakers_list(
    backend: StorageBackend,
    user_id: str,
    conv_id: str,
) -> list[str]:
    """Read speaker names from speakers.json.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        conv_id: Conversation ID.

    Returns:
        List of speaker display names (name if set, otherwise spk_NN label).
    """
    import json
    from hemory_vault.core_data.filesystem import conv_dir_path

    path = f"{conv_dir_path(user_id, conv_id)}/speakers.json"
    if not backend.exists(path):
        return []

    data = json.loads(backend.read_text(path))
    speakers_dict = data.get("speakers", {})
    result = []
    for label, info in sorted(speakers_dict.items()):
        name = info.get("name") if isinstance(info, dict) else None
        result.append(name if name else label)
    return result


def enhance_timeline_segment(
    backend: StorageBackend,
    user_id: str,
    base_name: str,
    conv_id: str,
    effective_duration_ms: int,
    silence_ratio: float,
    speaker_count: int,
    speakers: list[str],
) -> Optional[str]:
    """Enhance a timeline segment with post-processing data.

    Finds the segment by base_name, updates enhancement fields,
    and sets status to processed.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        base_name: Audio session identifier (YYYYMMDD_HHmmss).
        conv_id: Associated conversation ID.
        effective_duration_ms: Effective duration excluding silence.
        silence_ratio: Silence ratio (0.0-1.0).
        speaker_count: Number of speakers.
        speakers: Speaker name list.

    Returns:
        Timeline file path, or None if base segment not found.
    """
    from hemory_vault.core_data.filesystem import read_timeline

    # Archive by local date from base_name (user's local calendar date)
    date_str = f"{base_name[:4]}-{base_name[4:6]}-{base_name[6:8]}"
    existing = read_timeline(backend, user_id, date_str)

    if existing is None:
        logger.warning(f"Timeline file not found for {user_id}/{date_str}, cannot enhance {base_name}")
        return None

    # Find the segment
    segments = existing.get("segments", [])
    target = next((s for s in segments if s.get("base_name") == base_name), None)
    if target is None:
        logger.warning(f"Segment {base_name} not found in timeline {date_str}")
        return None

    # Build enhanced segment from existing data
    enhanced = TimelineSegment(
        base_name=target["base_name"],
        start_time=target["start_time"],
        end_time=target["end_time"],
        duration_ms=target["duration_ms"],
        segment_count=target["segment_count"],
        conv_id=conv_id,
        status=SegmentStatus.processed,
        effective_duration_ms=effective_duration_ms,
        silence_ratio=silence_ratio,
        speaker_count=speaker_count,
        speakers=speakers,
    )

    path = upsert_timeline_segment(backend, user_id, date_str, enhanced)
    logger.info(f"Timeline segment enhanced: {user_id}/{base_name} -> processed")
    return path
