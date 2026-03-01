"""Tests for timeline generation logic."""

from __future__ import annotations

import json
import pytest
from pathlib import Path

from hemory_vault.shared.storage.local import LocalStorageBackend
from hemory_vault.core_data.filesystem import (
    init_user_space,
    read_timeline,
    write_audio_metadata,
)
from hemory_vault.timeline.generator import (
    generate_base_timeline_segment,
    upsert_timeline_segment,
)
from hemory_vault.timeline.models import SegmentStatus, TimelineSegment


@pytest.fixture
def backend(tmp_path: Path) -> LocalStorageBackend:
    return LocalStorageBackend(tmp_path)


USER_ID = "user_abc123"
BASE_NAME = "20260222_143000"


def _make_audio_metadata(
    base_name: str = BASE_NAME,
    session_start: str = "2026-02-22T14:30:00Z",
    segments: list | None = None,
) -> dict:
    if segments is None:
        segments = [
            {"segmentIndex": 0, "status": "completed", "duration": 600},
            {"segmentIndex": 1, "status": "completed", "duration": 600},
            {"segmentIndex": 2, "status": "completed", "duration": 600},
        ]
    return {
        "schemaVersion": 1,
        "sessionId": base_name,
        "sessionStartTime": session_start,
        "segments": segments,
        "processing": {"status": "pending"},
    }


class TestGenerateBaseTimelineSegment:
    def test_generates_segment(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        write_audio_metadata(backend, USER_ID, BASE_NAME, _make_audio_metadata())

        seg = generate_base_timeline_segment(backend, USER_ID, BASE_NAME)
        assert seg is not None
        assert seg.base_name == BASE_NAME
        assert seg.start_time == "2026-02-22T14:30:00Z"
        assert seg.duration_ms == 1800000
        assert seg.segment_count == 3
        assert seg.status == SegmentStatus.uploaded
        assert seg.conv_id is None
        assert seg.effective_duration_ms is None

    def test_returns_none_for_missing_metadata(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        seg = generate_base_timeline_segment(backend, USER_ID, "20260222_999999")
        assert seg is None

    def test_returns_none_for_missing_session_start(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        meta = _make_audio_metadata()
        del meta["sessionStartTime"]
        write_audio_metadata(backend, USER_ID, BASE_NAME, meta)

        seg = generate_base_timeline_segment(backend, USER_ID, BASE_NAME)
        assert seg is None

    def test_returns_none_for_empty_segments(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        write_audio_metadata(backend, USER_ID, BASE_NAME, _make_audio_metadata(segments=[]))

        seg = generate_base_timeline_segment(backend, USER_ID, BASE_NAME)
        assert seg is None


class TestUpsertTimelineSegment:
    def test_insert_new_segment(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        seg = TimelineSegment(
            base_name=BASE_NAME,
            start_time="14:30:00",
            end_time="15:00:00",
            duration_ms=1800000,
            segment_count=3,
        )
        path = upsert_timeline_segment(backend, USER_ID, "2026-02-22", seg)
        assert path.endswith("0222.json")

        tl = read_timeline(backend, USER_ID, "2026-02-22")
        assert tl is not None
        assert tl["date"] == "2026-02-22"
        assert tl["version"] == 1
        assert len(tl["segments"]) == 1
        assert tl["segments"][0]["base_name"] == BASE_NAME

    def test_update_existing_segment(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        seg1 = TimelineSegment(
            base_name=BASE_NAME,
            start_time="14:30:00",
            end_time="15:00:00",
            duration_ms=1800000,
            segment_count=3,
        )
        upsert_timeline_segment(backend, USER_ID, "2026-02-22", seg1)

        # Update same segment with enhanced data
        seg2 = TimelineSegment(
            base_name=BASE_NAME,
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
        upsert_timeline_segment(backend, USER_ID, "2026-02-22", seg2)

        tl = read_timeline(backend, USER_ID, "2026-02-22")
        assert tl["version"] == 2
        assert len(tl["segments"]) == 1
        assert tl["segments"][0]["status"] == "processed"
        assert tl["segments"][0]["conv_id"] == "conv_20260222_143000"

    def test_multiple_segments_sorted(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)

        # Insert later segment first
        seg_late = TimelineSegment(
            base_name="20260222_160000",
            start_time="16:00:00",
            end_time="16:30:00",
            duration_ms=1800000,
            segment_count=2,
        )
        upsert_timeline_segment(backend, USER_ID, "2026-02-22", seg_late)

        # Insert earlier segment
        seg_early = TimelineSegment(
            base_name=BASE_NAME,
            start_time="14:30:00",
            end_time="15:00:00",
            duration_ms=1800000,
            segment_count=3,
        )
        upsert_timeline_segment(backend, USER_ID, "2026-02-22", seg_early)

        tl = read_timeline(backend, USER_ID, "2026-02-22")
        assert len(tl["segments"]) == 2
        assert tl["segments"][0]["base_name"] == BASE_NAME
        assert tl["segments"][1]["base_name"] == "20260222_160000"


class TestFinalizeIntegration:
    """Test that finalize → timeline generation works end-to-end."""

    def test_finalize_generates_timeline(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        write_audio_metadata(backend, USER_ID, BASE_NAME, _make_audio_metadata())

        # Simulate what finalize does after metadata update
        seg = generate_base_timeline_segment(backend, USER_ID, BASE_NAME)
        assert seg is not None
        date_str = f"{BASE_NAME[:4]}-{BASE_NAME[4:6]}-{BASE_NAME[6:8]}"
        upsert_timeline_segment(backend, USER_ID, date_str, seg)

        tl = read_timeline(backend, USER_ID, "2026-02-22")
        assert tl is not None
        assert len(tl["segments"]) == 1
        assert tl["segments"][0]["base_name"] == BASE_NAME
        assert tl["segments"][0]["status"] == "uploaded"
        assert tl["segments"][0]["duration_ms"] == 1800000
