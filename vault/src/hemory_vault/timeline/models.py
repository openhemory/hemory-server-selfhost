"""Timeline data models."""

from __future__ import annotations

from enum import Enum
from typing import Optional

from pydantic import BaseModel, Field


class SegmentStatus(str, Enum):
    """Timeline segment processing status."""

    uploaded = "uploaded"
    processed = "processed"
    failed = "failed"


class TimelineSegment(BaseModel):
    """A single recording session on the timeline."""

    base_name: str = Field(..., description="Audio session identifier (YYYYMMDD_HHmmss)")
    start_time: str = Field(..., description="Start time in ISO 8601 UTC format (e.g., 2026-02-22T06:30:00Z)")
    end_time: str = Field(..., description="End time in ISO 8601 UTC format (e.g., 2026-02-22T07:15:30Z)")
    duration_ms: int = Field(..., description="Total duration in milliseconds")
    segment_count: int = Field(..., description="Number of audio segments")
    conv_id: Optional[str] = Field(default=None, description="Associated conversation ID")
    status: SegmentStatus = Field(default=SegmentStatus.uploaded)
    effective_duration_ms: Optional[int] = Field(default=None, description="Effective duration excluding silence (ms)")
    silence_ratio: Optional[float] = Field(default=None, description="Silence ratio (0.0-1.0)")
    speaker_count: Optional[int] = Field(default=None, description="Number of speakers")
    speakers: Optional[list[str]] = Field(default=None, description="Speaker name list")


class DailyTimeline(BaseModel):
    """Timeline data for a single day."""

    date: str = Field(..., description="Date string (YYYY-MM-DD)")
    version: int = Field(default=1, description="Incremented on each update")
    updated_at: Optional[str] = Field(default=None, description="Last update timestamp (ISO 8601)")
    segments: list[TimelineSegment] = Field(default_factory=list)


class DailyTimelineSummary(BaseModel):
    """Summary of a single day's timeline for range queries."""

    date: str
    version: int
    segment_count: int = Field(..., description="Number of recording sessions")
    total_duration_ms: int = Field(..., description="Total recording duration (ms)")


class TimelineRangeResponse(BaseModel):
    """Response for date range timeline query."""

    start: str
    end: str
    days: list[DailyTimelineSummary] = Field(default_factory=list)


class TimelineEnhanceRequest(BaseModel):
    """Request body for POST /internal/timeline/enhance."""

    user_id: str
    base_name: str = Field(..., description="Audio session identifier (YYYYMMDD_HHmmss)")
    conv_id: str
    effective_duration_ms: int
    silence_ratio: float = Field(..., ge=0.0, le=1.0)
    speaker_count: int = Field(..., ge=0)
    speakers: list[str] = Field(default_factory=list)


class TimelineRebuildRequest(BaseModel):
    """Request body for POST /timeline/rebuild."""

    user_id: str
    date: Optional[str] = Field(default=None, description="Specific date (YYYY-MM-DD), or None for full rebuild")


class AISplitRequest(BaseModel):
    """Request body for POST /timeline/{date}/ai-split."""

    force: bool = Field(default=False, description="Force regenerate even if cached result exists")
    tz: Optional[str] = Field(default=None, description="Client timezone identifier (e.g. Asia/Shanghai)")
