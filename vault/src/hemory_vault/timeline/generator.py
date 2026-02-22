"""Timeline generation logic."""

from __future__ import annotations

import logging
from datetime import UTC, datetime, timedelta
from typing import Any, Optional

from hemory_vault.core_data.filesystem import (
    StorageBackend,
    read_audio_metadata,
    timeline_file_path,
    write_timeline_locked,
)
from hemory_vault.timeline.models import (
    DailyTimeline,
    SegmentStatus,
    TimelineSegment,
)

logger = logging.getLogger(__name__)


def _parse_base_name_time(base_name: str) -> datetime:
    """Parse base_name (YYYYMMDD_HHmmss) to naive datetime (no timezone)."""
    return datetime.strptime(base_name, "%Y%m%d_%H%M%S")


def _format_time_utc(dt: datetime) -> str:
    """Format datetime to ISO 8601 UTC format.
    
    Args:
        dt: datetime object (timezone-aware or naive, will be treated as UTC)
    
    Returns:
        ISO 8601 string with Z suffix (e.g., "2026-02-22T06:30:00Z")
    """
    if dt.tzinfo is None:
        # Naive datetime, assume UTC
        dt = dt.replace(tzinfo=UTC)
    else:
        # Convert to UTC
        dt = dt.astimezone(UTC)
    return dt.isoformat().replace("+00:00", "Z")


def _format_date(dt: datetime) -> str:
    """Format datetime to YYYY-MM-DD in UTC."""
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=UTC)
    else:
        dt = dt.astimezone(UTC)
    return dt.strftime("%Y-%m-%d")


def generate_base_timeline_segment(
    backend: StorageBackend,
    user_id: str,
    base_name: str,
) -> Optional[TimelineSegment]:
    """Generate a base timeline segment from audio metadata.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        base_name: Audio session identifier (YYYYMMDD_HHmmss).

    Returns:
        TimelineSegment with base fields populated, or None if metadata not found.
    """
    metadata = read_audio_metadata(backend, user_id, base_name)
    if not metadata:
        logger.warning(f"Audio metadata not found for {user_id}/{base_name}")
        return None

    # Extract session start time from metadata (UTC)
    session_start_str = metadata.get("sessionStartTime")
    if not session_start_str:
        logger.warning(f"sessionStartTime missing in metadata for {base_name}")
        return None

    try:
        # Parse as UTC (Watch App sends ISO 8601 with Z suffix)
        if session_start_str.endswith("Z"):
            session_start = datetime.fromisoformat(session_start_str.replace("Z", "+00:00"))
        elif "+" in session_start_str or session_start_str.count("-") > 2:
            # Has timezone offset
            session_start = datetime.fromisoformat(session_start_str)
        else:
            # No timezone: treat as UTC
            session_start = datetime.fromisoformat(session_start_str).replace(tzinfo=UTC)
    except (ValueError, AttributeError) as e:
        logger.error(f"Invalid sessionStartTime format for {base_name}: {session_start_str}, error: {e}")
        return None

    # Calculate total duration from segments
    segments = metadata.get("segments", [])
    if not segments:
        logger.warning(f"No segments found in metadata for {base_name}")
        return None

    total_duration_ms = sum((s.get("duration") or 0) * 1000 for s in segments)
    if total_duration_ms <= 0:
        logger.warning(f"Invalid total duration for {base_name}: {total_duration_ms}")
        return None

    # Calculate end time (UTC)
    session_end = session_start + timedelta(milliseconds=total_duration_ms)

    # Format times as ISO 8601 UTC
    start_time = _format_time_utc(session_start)
    end_time = _format_time_utc(session_end)

    # Create segment
    segment = TimelineSegment(
        base_name=base_name,
        start_time=start_time,
        end_time=end_time,
        duration_ms=total_duration_ms,
        segment_count=len(segments),
        status=SegmentStatus.uploaded,
    )

    return segment


def upsert_timeline_segment(
    backend: StorageBackend,
    user_id: str,
    date_str: str,
    segment: TimelineSegment,
) -> str:
    """Insert or update a timeline segment in the daily timeline file.

    Uses file locking to ensure atomic updates.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        date_str: Date string (YYYY-MM-DD).
        segment: TimelineSegment to insert or update.

    Returns:
        Relative path of the timeline file.
    """

    def updater(existing: Optional[dict[str, Any]]) -> dict[str, Any]:
        if existing is None:
            # Create new timeline
            timeline = DailyTimeline(
                date=date_str,
                version=1,
                updated_at=datetime.now(UTC).isoformat().replace("+00:00", "Z"),
                segments=[segment],
            )
        else:
            # Update existing timeline
            timeline = DailyTimeline(**existing)
            
            # Find existing segment with same base_name
            existing_idx = next(
                (i for i, s in enumerate(timeline.segments) if s.base_name == segment.base_name),
                None,
            )
            
            if existing_idx is not None:
                # Update existing segment
                timeline.segments[existing_idx] = segment
            else:
                # Insert new segment
                timeline.segments.append(segment)
            
            # Sort segments by start_time
            timeline.segments.sort(key=lambda s: s.start_time)
            
            # Increment version
            timeline.version += 1
            timeline.updated_at = datetime.now(UTC).isoformat().replace("+00:00", "Z")

        return timeline.model_dump()

    path = write_timeline_locked(backend, user_id, date_str, updater)
    return path
