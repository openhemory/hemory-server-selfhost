"""Tests for VAD engines."""

import json
from pathlib import Path
from unittest.mock import MagicMock, patch

import pytest

from hemory_worker.pipeline.vad import (
    FfmpegVAD,
    SileroVADOnnx,
    VADSegment,
    _merge_regions_greedy,
    create_vad_engine,
)


# ---------------------------------------------------------------------------
# _merge_regions_greedy tests
# ---------------------------------------------------------------------------

class TestMergeRegionsGreedy:
    def test_single_short_region(self):
        regions = [VADSegment(0, 5000)]
        result = _merge_regions_greedy(regions, max_duration=60)
        assert result == [VADSegment(0, 5000)]

    def test_merge_short_regions(self):
        regions = [
            VADSegment(0, 3000),
            VADSegment(5000, 8000),
            VADSegment(10000, 13000),
        ]
        result = _merge_regions_greedy(regions, max_duration=60)
        assert len(result) == 1
        assert result[0] == VADSegment(0, 13000)

    def test_merge_within_limit(self):
        regions = [
            VADSegment(0, 30000),
            VADSegment(32000, 50000),
        ]
        result = _merge_regions_greedy(regions, max_duration=60)
        assert len(result) == 1
        assert result[0] == VADSegment(0, 50000)

    def test_multiple_segments_needed(self):
        regions = [
            VADSegment(0, 50000),
            VADSegment(52000, 110000),
        ]
        result = _merge_regions_greedy(regions, max_duration=60)
        assert len(result) == 2

    def test_hard_cut_very_long_region(self):
        regions = [VADSegment(0, 120_000)]
        result = _merge_regions_greedy(regions, max_duration=60)
        assert len(result) == 2
        assert result[0] == VADSegment(0, 60000)
        assert result[1] == VADSegment(60000, 120000)


# ---------------------------------------------------------------------------
# FfmpegVAD tests
# ---------------------------------------------------------------------------

class TestFfmpegVAD:
    @patch("hemory_worker.pipeline.vad.subprocess.run")
    def test_detect_silences_parsing(self, mock_run):
        mock_run.return_value = MagicMock(
            returncode=0,
            stderr=(
                "[silencedetect @ 0x1] silence_start: 5.2\n"
                "[silencedetect @ 0x1] silence_end: 6.8 | silence_duration: 1.6\n"
                "[silencedetect @ 0x1] silence_start: 15.0\n"
                "[silencedetect @ 0x1] silence_end: 16.5 | silence_duration: 1.5\n"
            ),
        )

        vad = FfmpegVAD()
        silences = vad._detect_silences(Path("test.wav"))
        assert silences == [(5.2, 6.8), (15.0, 16.5)]

    @patch("hemory_worker.pipeline.vad.subprocess.run")
    def test_detect_inverts_silences(self, mock_run):
        def side_effect(cmd, **kwargs):
            if "ffprobe" in cmd:
                return MagicMock(
                    returncode=0,
                    stdout=json.dumps({"format": {"duration": "20.0"}}),
                )
            return MagicMock(
                returncode=0,
                stderr=(
                    "[silencedetect @ 0x1] silence_start: 5.0\n"
                    "[silencedetect @ 0x1] silence_end: 8.0 | silence_duration: 3.0\n"
                ),
            )

        mock_run.side_effect = side_effect
        vad = FfmpegVAD()
        regions = vad.detect(Path("test.wav"))

        assert len(regions) == 2
        assert regions[0] == VADSegment(0, 5000)
        assert regions[1] == VADSegment(8000, 20000)


# ---------------------------------------------------------------------------
# create_vad_engine tests
# ---------------------------------------------------------------------------

class TestCreateVADEngine:
    def test_create_silero(self):
        engine = create_vad_engine("silero", 0.6)
        assert isinstance(engine, SileroVADOnnx)
        assert engine.threshold == 0.6

    def test_create_ffmpeg(self):
        engine = create_vad_engine("ffmpeg", 0.5)
        assert isinstance(engine, FfmpegVAD)

    def test_unknown_engine(self):
        with pytest.raises(ValueError, match="Unknown VAD engine"):
            create_vad_engine("unknown")
