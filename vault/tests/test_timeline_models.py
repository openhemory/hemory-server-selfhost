"""Tests for timeline data models."""

from __future__ import annotations

import json

import pytest
from pydantic import ValidationError

from hemory_vault.timeline.models import (
    DailyTimeline,
    DailyTimelineSummary,
    SegmentStatus,
    TimelineEnhanceRequest,
    TimelineRangeResponse,
    TimelineRebuildRequest,
    TimelineSegment,
)


class TestSegmentStatus:
    def test_values(self) -> None:
        assert SegmentStatus.uploaded == "uploaded"
        assert SegmentStatus.processed == "processed"
        assert SegmentStatus.failed == "failed"

    def test_invalid_status(self) -> None:
        with pytest.raises(ValidationError):
            TimelineSegment(
                base_name="20260222_143000",
                start_time="14:30:00",
                end_time="15:00:00",
                duration_ms=1800000,
                segment_count=3,
                status="invalid",
            )


class TestTimelineSegment:
    def test_base_segment(self) -> None:
        seg = TimelineSegment(
            base_name="20260222_143000",
            start_time="14:30:00",
            end_time="15:00:00",
            duration_ms=1800000,
            segment_count=3,
        )
        assert seg.status == SegmentStatus.uploaded
        assert seg.conv_id is None
        assert seg.effective_duration_ms is None
        assert seg.silence_ratio is None
        assert seg.speaker_count is None
        assert seg.speakers is None

    def test_enhanced_segment(self) -> None:
        seg = TimelineSegment(
            base_name="20260222_143000",
            start_time="14:30:00",
            end_time="15:00:00",
            duration_ms=1800000,
            segment_count=3,
            conv_id="conv_20260222_143000",
            status=SegmentStatus.processed,
            effective_duration_ms=1500000,
            silence_ratio=0.17,
            speaker_count=2,
            speakers=["Alice", "spk_02"],
        )
        assert seg.status == SegmentStatus.processed
        assert seg.conv_id == "conv_20260222_143000"
        assert seg.effective_duration_ms == 1500000
        assert seg.silence_ratio == 0.17
        assert seg.speakers == ["Alice", "spk_02"]

    def test_serialization_roundtrip(self) -> None:
        seg = TimelineSegment(
            base_name="20260222_143000",
            start_time="14:30:00",
            end_time="15:00:00",
            duration_ms=1800000,
            segment_count=3,
            status=SegmentStatus.failed,
        )
        data = json.loads(seg.model_dump_json())
        restored = TimelineSegment(**data)
        assert restored == seg
        assert restored.status == SegmentStatus.failed


class TestDailyTimeline:
    def test_empty_timeline(self) -> None:
        tl = DailyTimeline(date="2026-02-22")
        assert tl.version == 1
        assert tl.updated_at is None
        assert tl.segments == []

    def test_timeline_with_segments(self) -> None:
        seg = TimelineSegment(
            base_name="20260222_143000",
            start_time="14:30:00",
            end_time="15:00:00",
            duration_ms=1800000,
            segment_count=3,
        )
        tl = DailyTimeline(
            date="2026-02-22",
            version=2,
            updated_at="2026-02-22T15:00:00Z",
            segments=[seg],
        )
        assert len(tl.segments) == 1
        assert tl.segments[0].base_name == "20260222_143000"

    def test_serialization_roundtrip(self) -> None:
        seg = TimelineSegment(
            base_name="20260222_143000",
            start_time="14:30:00",
            end_time="15:00:00",
            duration_ms=1800000,
            segment_count=3,
        )
        tl = DailyTimeline(
            date="2026-02-22",
            version=3,
            updated_at="2026-02-22T16:00:00Z",
            segments=[seg],
        )
        data = json.loads(tl.model_dump_json())
        restored = DailyTimeline(**data)
        assert restored == tl


class TestDailyTimelineSummary:
    def test_summary(self) -> None:
        s = DailyTimelineSummary(
            date="2026-02-22",
            version=5,
            segment_count=3,
            total_duration_ms=5400000,
        )
        assert s.segment_count == 3
        assert s.total_duration_ms == 5400000


class TestTimelineRangeResponse:
    def test_empty_range(self) -> None:
        r = TimelineRangeResponse(start="2026-02-01", end="2026-02-28")
        assert r.days == []

    def test_range_with_days(self) -> None:
        r = TimelineRangeResponse(
            start="2026-02-01",
            end="2026-02-28",
            days=[
                DailyTimelineSummary(date="2026-02-10", version=2, segment_count=1, total_duration_ms=3600000),
                DailyTimelineSummary(date="2026-02-22", version=5, segment_count=3, total_duration_ms=5400000),
            ],
        )
        assert len(r.days) == 2


class TestTimelineEnhanceRequest:
    def test_valid_request(self) -> None:
        req = TimelineEnhanceRequest(
            user_id="user_abc",
            base_name="20260222_143000",
            conv_id="conv_20260222_143000",
            effective_duration_ms=1500000,
            silence_ratio=0.17,
            speaker_count=2,
            speakers=["Alice", "spk_02"],
        )
        assert req.silence_ratio == 0.17

    def test_silence_ratio_out_of_range(self) -> None:
        with pytest.raises(ValidationError):
            TimelineEnhanceRequest(
                user_id="user_abc",
                base_name="20260222_143000",
                conv_id="conv_20260222_143000",
                effective_duration_ms=1500000,
                silence_ratio=1.5,
                speaker_count=2,
            )

    def test_negative_speaker_count(self) -> None:
        with pytest.raises(ValidationError):
            TimelineEnhanceRequest(
                user_id="user_abc",
                base_name="20260222_143000",
                conv_id="conv_20260222_143000",
                effective_duration_ms=1500000,
                silence_ratio=0.1,
                speaker_count=-1,
            )


class TestTimelineRebuildRequest:
    def test_single_day_rebuild(self) -> None:
        req = TimelineRebuildRequest(user_id="user_abc", date="2026-02-22")
        assert req.date == "2026-02-22"

    def test_full_rebuild(self) -> None:
        req = TimelineRebuildRequest(user_id="user_abc")
        assert req.date is None
