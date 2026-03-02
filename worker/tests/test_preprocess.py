"""Tests for audio preprocessing pipeline."""

import json
from pathlib import Path
from unittest.mock import AsyncMock, MagicMock, patch

import pytest

from hemory_worker.pipeline.preprocess import AudioPreprocessor, PreprocessingError, _is_standard_wav


@pytest.fixture
def preprocessor():
    """Create preprocessor with mocked VAD and ASR."""
    with patch("hemory_worker.pipeline.preprocess.create_vad_engine") as mock_vad, \
         patch("hemory_worker.pipeline.preprocess.create_asr_backend") as mock_asr:
        mock_vad_instance = MagicMock()
        mock_vad.return_value = mock_vad_instance

        mock_asr_instance = MagicMock()
        mock_asr_instance.max_segment_duration = 60
        mock_asr.return_value = mock_asr_instance

        p = AudioPreprocessor(
            vad_engine="silero",
            vad_threshold=0.5,
            preprocess_asr_backend="apple",
        )
        yield p


class TestTranscode:
    @patch("hemory_worker.pipeline.preprocess.subprocess.run")
    def test_unsupported_format(self, mock_run, tmp_path):
        input_path = tmp_path / "test.opus"
        input_path.write_bytes(b"data")
        output_path = tmp_path / "output.wav"

        with pytest.raises(PreprocessingError, match="Unsupported audio format"):
            AudioPreprocessor._transcode(input_path, output_path)

    @patch("hemory_worker.pipeline.preprocess.subprocess.run")
    def test_wav_also_transcoded(self, mock_run, tmp_path):
        mock_run.return_value = MagicMock(returncode=0, stderr="")
        input_path = tmp_path / "test.wav"
        input_path.write_bytes(b"wav data")
        output_path = tmp_path / "output.wav"
        output_path.write_bytes(b"wav result")

        AudioPreprocessor._transcode(input_path, output_path)
        mock_run.assert_called_once()
        cmd = mock_run.call_args[0][0]
        assert "speechnorm" in " ".join(cmd)

    @patch("hemory_worker.pipeline.preprocess.subprocess.run")
    def test_ffmpeg_conversion(self, mock_run, tmp_path):
        mock_run.return_value = MagicMock(returncode=0, stderr="")
        input_path = tmp_path / "test.aac"
        input_path.write_bytes(b"aac data")
        output_path = tmp_path / "output.wav"
        output_path.write_bytes(b"wav result")

        AudioPreprocessor._transcode(input_path, output_path)
        mock_run.assert_called_once()

    @patch("hemory_worker.pipeline.preprocess.subprocess.run")
    def test_ffmpeg_failure(self, mock_run, tmp_path):
        mock_run.return_value = MagicMock(returncode=1, stderr="error msg")
        input_path = tmp_path / "test.aac"
        input_path.write_bytes(b"data")
        output_path = tmp_path / "output.wav"

        with pytest.raises(PreprocessingError, match="FFmpeg conversion failed"):
            AudioPreprocessor._transcode(input_path, output_path)

    @patch("hemory_worker.pipeline.preprocess.subprocess.run", side_effect=FileNotFoundError)
    def test_ffmpeg_not_found(self, mock_run, tmp_path):
        input_path = tmp_path / "test.m4a"
        input_path.write_bytes(b"data")
        output_path = tmp_path / "output.wav"

        with pytest.raises(PreprocessingError, match="FFmpeg not found"):
            AudioPreprocessor._transcode(input_path, output_path)


class TestIsStandardWav:
    @patch("hemory_worker.pipeline.preprocess.subprocess.run")
    def test_standard_wav(self, mock_run):
        mock_run.return_value = MagicMock(
            returncode=0,
            stdout=json.dumps({
                "streams": [{
                    "sample_rate": "16000",
                    "channels": 1,
                    "codec_name": "pcm_s16le",
                }]
            }),
        )
        assert _is_standard_wav(Path("test.wav")) is True

    @patch("hemory_worker.pipeline.preprocess.subprocess.run")
    def test_non_standard_sample_rate(self, mock_run):
        mock_run.return_value = MagicMock(
            returncode=0,
            stdout=json.dumps({
                "streams": [{
                    "sample_rate": "44100",
                    "channels": 1,
                    "codec_name": "pcm_s16le",
                }]
            }),
        )
        assert _is_standard_wav(Path("test.wav")) is False

    @patch("hemory_worker.pipeline.preprocess.subprocess.run")
    def test_ffprobe_failure(self, mock_run):
        mock_run.return_value = MagicMock(returncode=1, stdout="")
        assert _is_standard_wav(Path("test.wav")) is False
