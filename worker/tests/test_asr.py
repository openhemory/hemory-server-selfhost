"""Tests for Apple ASR backend."""

from pathlib import Path
from unittest.mock import AsyncMock, MagicMock, patch

import pytest

from hemory_worker.pipeline.asr import ASRSegment, create_asr_backend
from hemory_worker.pipeline.asr_apple import (
    AppleASRBackend,
    extract_segment_audio,
    offset_asr_segments,
)


class TestCreateAsrBackend:
    def test_create_apple(self):
        backend = create_asr_backend("apple")
        assert isinstance(backend, AppleASRBackend)
        assert backend.name == "apple"
        assert backend.max_segment_duration == 60

    def test_unknown_backend(self):
        with pytest.raises(ValueError, match="Unknown preprocess ASR backend"):
            create_asr_backend("unknown")


class TestOffsetAsrSegments:
    def test_offset(self):
        segments = [
            ASRSegment(text="hello", start_ms=0, end_ms=1000),
            ASRSegment(text="world", start_ms=1500, end_ms=3000),
        ]
        result = offset_asr_segments(segments, 5000)
        assert result[0].start_ms == 5000
        assert result[0].end_ms == 6000
        assert result[1].start_ms == 6500
        assert result[1].end_ms == 8000

    def test_empty(self):
        assert offset_asr_segments([], 1000) == []


class TestExtractSegmentAudio:
    @patch("hemory_worker.pipeline.asr_apple.subprocess.run")
    def test_extract_calls_ffmpeg(self, mock_run, tmp_path):
        mock_run.return_value = MagicMock(returncode=0, stderr="")
        src = tmp_path / "source.wav"
        src.write_bytes(b"data")
        out = tmp_path / "chunk.wav"

        extract_segment_audio(src, 5000, 10000, out)

        mock_run.assert_called_once()
        cmd = mock_run.call_args[0][0]
        assert "-ss" in cmd
        assert "5.000" in cmd
        assert "-t" in cmd
        assert "5.000" in cmd

    @patch("hemory_worker.pipeline.asr_apple.subprocess.run")
    def test_extract_failure(self, mock_run, tmp_path):
        mock_run.return_value = MagicMock(returncode=1, stderr="error")
        src = tmp_path / "source.wav"
        src.write_bytes(b"data")
        out = tmp_path / "chunk.wav"

        with pytest.raises(RuntimeError, match="ffmpeg segment extraction failed"):
            extract_segment_audio(src, 0, 1000, out)
