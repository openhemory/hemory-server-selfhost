"""Timeline rebuild logic."""

from __future__ import annotations

import logging
import re
from pathlib import Path
from typing import Optional

from hemory_vault.core_data.filesystem import (
    StorageBackend,
    audio_dir_path,
    delete_timeline,
    read_audio_metadata,
)
from hemory_vault.timeline.enhancer import (
    compute_effective_duration_from_srt,
    read_speakers_list,
)
from hemory_vault.timeline.generator import (
    generate_base_timeline_segment,
    upsert_timeline_segment,
)
from hemory_vault.timeline.models import SegmentStatus, TimelineSegment

logger = logging.getLogger(__name__)

# Pattern to match audio date directories: YYYY/MMDD
_DATE_DIR_PATTERN = re.compile(r"^(\d{4})/(\d{4})$")
# Pattern to match base_name: YYYYMMDD_HHmmss
_BASE_NAME_PATTERN = re.compile(r"^\d{8}_\d{6}$")


def rebuild_day_timeline(
    backend: StorageBackend,
    user_id: str,
    date_str: str,
) -> int:
    """Rebuild timeline for a specific date by scanning audio metadata.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        date_str: Date string (YYYY-MM-DD) from user's local calendar.

    Returns:
        Number of segments generated.
    """
    from hemory_vault.shared.storage.local import LocalStorageBackend

    # Delete existing timeline for this date
    delete_timeline(backend, user_id, date_str)

    # Parse date components
    year = date_str[:4]
    mmdd = date_str[5:7] + date_str[8:10]

    # Scan audio directory for this date
    audio_base = f"{user_id}/audio/{year}/{mmdd}"
    if not backend.exists(audio_base):
        logger.info(f"No audio directory for {user_id}/{date_str}")
        return 0

    if not isinstance(backend, LocalStorageBackend):
        logger.warning("Rebuild requires LocalStorageBackend")
        return 0

    audio_abs = backend.resolve_path(audio_base)
    if not audio_abs.is_dir():
        return 0

    segment_count = 0
    for entry in sorted(audio_abs.iterdir()):
        # Audio metadata files are {base_name}.json directly in the MMDD dir
        if not entry.is_file() or not entry.name.endswith(".json"):
            continue
        base_name = entry.stem
        if not _BASE_NAME_PATTERN.match(base_name):
            continue

        # Generate base segment from audio metadata
        seg = generate_base_timeline_segment(backend, user_id, base_name)
        if seg is None:
            continue

        # Check if conversation exists and has SRT for enhancement
        conv_id = f"conv_{base_name}"
        from hemory_vault.core_data.filesystem import conv_dir_path
        srt_path = f"{conv_dir_path(user_id, conv_id)}/conv.srt"

        if backend.exists(srt_path):
            # Enhance with SRT data
            srt_content = backend.read_text(srt_path)
            effective_ms, silence_ratio = compute_effective_duration_from_srt(srt_content)
            speakers = read_speakers_list(backend, user_id, conv_id)

            seg = TimelineSegment(
                base_name=seg.base_name,
                start_time=seg.start_time,
                end_time=seg.end_time,
                duration_ms=seg.duration_ms,
                segment_count=seg.segment_count,
                conv_id=conv_id,
                status=SegmentStatus.processed,
                effective_duration_ms=effective_ms,
                silence_ratio=silence_ratio,
                speaker_count=len(speakers),
                speakers=speakers,
            )

        upsert_timeline_segment(backend, user_id, date_str, seg)
        segment_count += 1

    logger.info(f"Rebuilt timeline for {user_id}/{date_str}: {segment_count} segments")
    return segment_count


def rebuild_all_timelines(
    backend: StorageBackend,
    user_id: str,
) -> dict[str, int]:
    """Rebuild all timelines for a user by scanning all audio directories.

    Also cleans up orphaned timeline files.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.

    Returns:
        Dict mapping date_str to segment count for each rebuilt day.
    """
    from hemory_vault.shared.storage.local import LocalStorageBackend

    if not isinstance(backend, LocalStorageBackend):
        logger.warning("Full rebuild requires LocalStorageBackend")
        return {}

    # Collect all dates with audio data (from directory structure)
    audio_root = backend.resolve_path(f"{user_id}/audio")
    dates_with_audio: set[str] = set()

    if audio_root.is_dir():
        for year_dir in sorted(audio_root.iterdir()):
            if not year_dir.is_dir() or not re.match(r"^\d{4}$", year_dir.name):
                continue
            for mmdd_dir in sorted(year_dir.iterdir()):
                if not mmdd_dir.is_dir() or not re.match(r"^\d{4}$", mmdd_dir.name):
                    continue
                date_str = f"{year_dir.name}-{mmdd_dir.name[:2]}-{mmdd_dir.name[2:]}"
                dates_with_audio.add(date_str)

    # Rebuild each date
    results: dict[str, int] = {}
    total = len(dates_with_audio)
    for i, date_str in enumerate(sorted(dates_with_audio), 1):
        count = rebuild_day_timeline(backend, user_id, date_str)
        results[date_str] = count
        logger.info(f"Rebuild progress: {i}/{total} dates processed")

    # Clean up orphaned timeline files
    timeline_root = backend.resolve_path(f"{user_id}/timeline")
    if timeline_root.is_dir():
        for year_dir in timeline_root.iterdir():
            if not year_dir.is_dir():
                continue
            for tl_file in year_dir.iterdir():
                if not tl_file.name.endswith(".json"):
                    continue
                mmdd = tl_file.stem
                date_str = f"{year_dir.name}-{mmdd[:2]}-{mmdd[2:]}"
                if date_str not in dates_with_audio:
                    tl_file.unlink()
                    logger.info(f"Cleaned up orphaned timeline: {date_str}")

    logger.info(f"Full rebuild complete for {user_id}: {len(results)} dates, "
                f"{sum(results.values())} total segments")
    return results
