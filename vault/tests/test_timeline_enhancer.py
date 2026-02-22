"""Tests for timeline enhancement logic."""

from __future__ import annotations

import json
import pytest
from pathlib import Path

from hemory_vault.shared.storage.local import LocalStorageBackend
from hemory_vault.core_data.filesystem import (
    init_user_space,
    read_timeline,
    write_audio_metadata,
    write_speakers,
    write_srt,
    create_conversation_dir,
)
from hemory_vault.timeline.enhancer import (
    compute_effective_duration_from_srt,
    enhance_timeline_segment,
    read_speakers_list,
)
from hemory_vault.timeline.generator import (
    generate_base_timeline_segment,
    upsert_timeline_segment,
)
from hemory_vault.timeline.models import SegmentStatus


@pytest.fixture
def backend(tmp_path: Path) -> LocalStorageBackend:
    return LocalStorageBackend(tmp_path)


USER_ID = "user_abc123"
BASE_NAME = "20260222_143000"
CONV_ID = "conv_20260222_143000"

SAMPLE_SRT = """1
00:00:00,000 --> 00:00:05,000
[spk_00] Hello, how are you?

2
00:00:06,000 --> 00:00:10,000
[spk_01] I'm fine, thanks.

3
00:00:12,000 --> 00:00:18,000
[spk_00] Great, let's get started.
"""


class TestComputeEffectiveDuration:
    def test_basic_srt(self) -> None:
        effective_ms, silence_ratio = compute_effective_duration_from_srt(SAMPLE_SRT)
        # Block durations: 5000 + 4000 + 6000 = 15000ms
        assert effective_ms == 15000
        # Total span: 18000 - 0 = 18000ms
        # Silence ratio: 1 - 15000/18000 = 0.1667
        assert 0.16 < silence_ratio < 0.17

    def test_empty_srt(self) -> None:
        effective_ms, silence_ratio = compute_effective_duration_from_srt("")
        assert effective_ms == 0
        assert silence_ratio == 0.0

    def test_single_block(self) -> None:
        srt = "1\n00:00:00,000 --> 00:00:10,000\nHello\n"
        effective_ms, silence_ratio = compute_effective_duration_from_srt(srt)
        assert effective_ms == 10000
        assert silence_ratio == 0.0

    def test_no_silence(self) -> None:
        srt = """1
00:00:00,000 --> 00:00:05,000
Hello

2
00:00:05,000 --> 00:00:10,000
World
"""
        effective_ms, silence_ratio = compute_effective_duration_from_srt(srt)
        assert effective_ms == 10000
        assert silence_ratio == 0.0


class TestReadSpeakersList:
    def test_reads_speakers(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        create_conversation_dir(backend, USER_ID, CONV_ID)
        speakers = {
            "spk_00": {"name": "Alice", "voiceprint_id": "vp_001"},
            "spk_01": {"name": None, "voiceprint_id": None},
        }
        write_speakers(backend, USER_ID, CONV_ID, speakers)

        result = read_speakers_list(backend, USER_ID, CONV_ID)
        assert result == ["Alice", "spk_01"]

    def test_no_speakers_file(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        result = read_speakers_list(backend, USER_ID, CONV_ID)
        assert result == []


class TestEnhanceTimelineSegment:
    def _setup_base_timeline(self, backend: LocalStorageBackend) -> None:
        """Create audio metadata and base timeline segment."""
        init_user_space(backend, USER_ID)
        metadata = {
            "schemaVersion": 1,
            "sessionId": BASE_NAME,
            "sessionStartTime": "2026-02-22T14:30:00Z",
            "segments": [
                {"segmentIndex": 0, "status": "completed", "duration": 600},
                {"segmentIndex": 1, "status": "completed", "duration": 600},
                {"segmentIndex": 2, "status": "completed", "duration": 600},
            ],
            "processing": {"status": "pending"},
        }
        write_audio_metadata(backend, USER_ID, BASE_NAME, metadata)
        seg = generate_base_timeline_segment(backend, USER_ID, BASE_NAME)
        assert seg is not None
        upsert_timeline_segment(backend, USER_ID, "2026-02-22", seg)

    def test_enhance_segment(self, backend: LocalStorageBackend) -> None:
        self._setup_base_timeline(backend)

        path = enhance_timeline_segment(
            backend=backend,
            user_id=USER_ID,
            base_name=BASE_NAME,
            conv_id=CONV_ID,
            effective_duration_ms=1500000,
            silence_ratio=0.17,
            speaker_count=2,
            speakers=["Alice", "spk_01"],
        )
        assert path is not None

        tl = read_timeline(backend, USER_ID, "2026-02-22")
        seg = tl["segments"][0]
        assert seg["status"] == "processed"
        assert seg["conv_id"] == CONV_ID
        assert seg["effective_duration_ms"] == 1500000
        assert seg["silence_ratio"] == 0.17
        assert seg["speaker_count"] == 2
        assert seg["speakers"] == ["Alice", "spk_01"]
        assert tl["version"] == 2

    def test_enhance_missing_timeline(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        result = enhance_timeline_segment(
            backend=backend,
            user_id=USER_ID,
            base_name=BASE_NAME,
            conv_id=CONV_ID,
            effective_duration_ms=1500000,
            silence_ratio=0.17,
            speaker_count=2,
            speakers=["Alice"],
        )
        assert result is None

    def test_enhance_missing_segment(self, backend: LocalStorageBackend) -> None:
        self._setup_base_timeline(backend)
        result = enhance_timeline_segment(
            backend=backend,
            user_id=USER_ID,
            base_name="20260222_999999",
            conv_id="conv_20260222_999999",
            effective_duration_ms=1000,
            silence_ratio=0.1,
            speaker_count=1,
            speakers=["Bob"],
        )
        assert result is None
