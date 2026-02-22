"""Tests for audio preprocessing module."""

import json
from pathlib import Path
from unittest.mock import MagicMock, patch

import pytest

from hemory_worker.pipeline.preprocess import AudioPreprocessor, PreprocessingError


@pytest.fixture
def preprocessor():
    """Create audio preprocessor instance."""
    return AudioPreprocessor(denoise_enabled=True, vad_threshold=0.5)


@pytest.fixture
def temp_audio_dir(tmp_path):
    """Create temporary directory for audio files."""
    audio_dir = tmp_path / "audio"
    audio_dir.mkdir()
    return audio_dir


@pytest.fixture
def mock_ffmpeg_success():
    """Mock successful FFmpeg execution."""
    with patch("subprocess.run") as mock_run:
        mock_result = MagicMock()
        mock_result.returncode = 0
        mock_result.stderr = ""
        mock_run.return_value = mock_result
        yield mock_run


@pytest.fixture
def mock_ffprobe_standard_format():
    """Mock ffprobe returning standard format info."""
    with patch("subprocess.run") as mock_run:
        mock_result = MagicMock()
        mock_result.returncode = 0
        mock_result.stdout = json.dumps({
            "streams": [{
                "sample_rate": "16000",
                "channels": 1,
                "codec_name": "pcm_s16le"
            }]
        })
        mock_run.return_value = mock_result
        yield mock_run


def test_preprocessor_initialization():
    """Test preprocessor initialization."""
    preprocessor = AudioPreprocessor(denoise_enabled=False, vad_threshold=0.7)
    assert preprocessor.denoise_enabled is False
    assert preprocessor.vad_threshold == 0.7


def test_convert_to_standard_format_input_not_found(preprocessor, temp_audio_dir):
    """Test conversion with non-existent input file."""
    input_path = temp_audio_dir / "nonexistent.aac"
    output_path = temp_audio_dir / "output.wav"

    with pytest.raises(PreprocessingError, match="Input file not found"):
        preprocessor._convert_to_standard_format(input_path, output_path)


def test_convert_to_standard_format_already_standard(
    preprocessor, temp_audio_dir, mock_ffprobe_standard_format
):
    """Test conversion when audio is already in standard format."""
    input_path = temp_audio_dir / "input.wav"
    output_path = temp_audio_dir / "output.wav"
    
    # Create dummy input file
    input_path.write_bytes(b"dummy wav data")

    preprocessor._convert_to_standard_format(input_path, output_path)

    # Should have copied the file
    assert output_path.exists()


def test_convert_to_standard_format_ffmpeg_success(
    preprocessor, temp_audio_dir, mock_ffmpeg_success
):
    """Test successful FFmpeg conversion."""
    input_path = temp_audio_dir / "input.aac"
    output_path = temp_audio_dir / "output.wav"
    
    # Create dummy input file
    input_path.write_bytes(b"dummy aac data")
    
    # Mock _is_standard_format to return False
    with patch.object(preprocessor, "_is_standard_format", return_value=False):
        # Mock _verify_audio_format to pass
        with patch.object(preprocessor, "_verify_audio_format"):
            # Create output file to simulate FFmpeg
            output_path.write_bytes(b"dummy wav output")
            
            preprocessor._convert_to_standard_format(input_path, output_path)

    # Verify FFmpeg was called
    mock_ffmpeg_success.assert_called()
    call_args = mock_ffmpeg_success.call_args[0][0]
    assert "ffmpeg" in call_args
    assert "-ar" in call_args
    assert "16000" in call_args


def test_convert_to_standard_format_ffmpeg_failure(
    preprocessor, temp_audio_dir
):
    """Test FFmpeg conversion failure."""
    input_path = temp_audio_dir / "input.aac"
    output_path = temp_audio_dir / "output.wav"
    
    input_path.write_bytes(b"dummy aac data")

    with patch.object(preprocessor, "_is_standard_format", return_value=False):
        with patch("subprocess.run") as mock_run:
            mock_result = MagicMock()
            mock_result.returncode = 1
            mock_result.stderr = "FFmpeg error"
            mock_run.return_value = mock_result

            with pytest.raises(PreprocessingError, match="FFmpeg conversion failed"):
                preprocessor._convert_to_standard_format(input_path, output_path)


def test_convert_to_standard_format_ffmpeg_not_found(
    preprocessor, temp_audio_dir
):
    """Test FFmpeg not installed."""
    input_path = temp_audio_dir / "input.aac"
    output_path = temp_audio_dir / "output.wav"
    
    input_path.write_bytes(b"dummy aac data")

    with patch.object(preprocessor, "_is_standard_format", return_value=False):
        with patch("subprocess.run", side_effect=FileNotFoundError):
            with pytest.raises(PreprocessingError, match="FFmpeg not found"):
                preprocessor._convert_to_standard_format(input_path, output_path)


def test_verify_audio_format_correct(preprocessor, temp_audio_dir):
    """Test verifying correct audio format."""
    audio_path = temp_audio_dir / "audio.wav"
    audio_path.write_bytes(b"dummy wav")

    with patch("subprocess.run") as mock_run:
        mock_result = MagicMock()
        mock_result.returncode = 0
        mock_result.stdout = json.dumps({
            "streams": [{"sample_rate": "16000", "channels": "1"}]
        })
        mock_run.return_value = mock_result

        # Should not raise
        preprocessor._verify_audio_format(audio_path)


def test_verify_audio_format_wrong_sample_rate(preprocessor, temp_audio_dir):
    """Test verifying audio with wrong sample rate."""
    audio_path = temp_audio_dir / "audio.wav"
    audio_path.write_bytes(b"dummy wav")

    with patch("subprocess.run") as mock_run:
        mock_result = MagicMock()
        mock_result.returncode = 0
        mock_result.stdout = json.dumps({
            "streams": [{"sample_rate": "44100", "channels": "1"}]
        })
        mock_run.return_value = mock_result

        with pytest.raises(PreprocessingError, match="Invalid sample rate"):
            preprocessor._verify_audio_format(audio_path)


def test_verify_audio_format_wrong_channels(preprocessor, temp_audio_dir):
    """Test verifying audio with wrong channel count."""
    audio_path = temp_audio_dir / "audio.wav"
    audio_path.write_bytes(b"dummy wav")

    with patch("subprocess.run") as mock_run:
        mock_result = MagicMock()
        mock_result.returncode = 0
        mock_result.stdout = json.dumps({
            "streams": [{"sample_rate": "16000", "channels": "2"}]
        })
        mock_run.return_value = mock_result

        with pytest.raises(PreprocessingError, match="Invalid channel count"):
            preprocessor._verify_audio_format(audio_path)


def test_denoise_audio_success(preprocessor, temp_audio_dir, mock_ffmpeg_success):
    """Test successful audio denoising."""
    audio_path = temp_audio_dir / "audio.wav"
    audio_path.write_bytes(b"original audio")
    
    # Create denoised file to simulate FFmpeg output
    denoised_path = audio_path.with_suffix(".denoised.wav")
    
    def side_effect(*args, **kwargs):
        denoised_path.write_bytes(b"denoised audio")
        mock_result = MagicMock()
        mock_result.returncode = 0
        return mock_result
    
    mock_ffmpeg_success.side_effect = side_effect

    preprocessor._denoise_audio(audio_path)

    # Verify FFmpeg was called with afftdn filter
    call_args = mock_ffmpeg_success.call_args[0][0]
    assert "afftdn" in " ".join(call_args)


def test_denoise_audio_disabled(temp_audio_dir):
    """Test preprocessing with denoising disabled."""
    preprocessor = AudioPreprocessor(denoise_enabled=False)
    audio_path = temp_audio_dir / "audio.wav"
    audio_path.write_bytes(b"audio data")

    # Mock _convert_to_standard_format and _detect_voice_activity
    with patch.object(preprocessor, "_convert_to_standard_format"):
        with patch.object(preprocessor, "_detect_voice_activity", return_value=[]):
            result = preprocessor.preprocess(audio_path, temp_audio_dir / "output")

    # Denoising should not have been called (no error means it was skipped)
    assert "vad_segments" in result


def test_detect_voice_activity_with_speech(preprocessor, temp_audio_dir):
    """Test VAD detection with speech segments."""
    audio_path = temp_audio_dir / "audio.wav"
    audio_path.write_bytes(b"dummy wav")

    # Mock torch and VAD
    mock_model = MagicMock()
    mock_get_speech_timestamps = MagicMock(return_value=[
        {"start": 0, "end": 80000},  # 5 seconds at 16kHz
        {"start": 96000, "end": 160000},  # 4 seconds
    ])
    mock_utils = (mock_get_speech_timestamps, None, None, None, None)
    
    with patch.dict("sys.modules", {"torch": MagicMock(), "torchaudio": MagicMock()}):
        import sys
        sys.modules["torch"].hub.load = MagicMock(return_value=(mock_model, mock_utils))
        sys.modules["torchaudio"].load = MagicMock(return_value=(MagicMock(), 16000))
        
        segments = preprocessor._detect_voice_activity(audio_path)

    assert len(segments) == 2
    assert segments[0]["start_ms"] == 0
    assert segments[0]["end_ms"] == 5000
    assert segments[1]["start_ms"] == 6000
    assert segments[1]["end_ms"] == 10000


def test_detect_voice_activity_silent_audio(preprocessor, temp_audio_dir):
    """Test VAD detection with silent audio."""
    audio_path = temp_audio_dir / "audio.wav"
    audio_path.write_bytes(b"dummy wav")

    # Mock torch and VAD returning no segments
    mock_model = MagicMock()
    mock_get_speech_timestamps = MagicMock(return_value=[])
    mock_utils = (mock_get_speech_timestamps, None, None, None, None)
    
    with patch.dict("sys.modules", {"torch": MagicMock(), "torchaudio": MagicMock()}):
        import sys
        sys.modules["torch"].hub.load = MagicMock(return_value=(mock_model, mock_utils))
        sys.modules["torchaudio"].load = MagicMock(return_value=(MagicMock(), 16000))
        
        segments = preprocessor._detect_voice_activity(audio_path)

    assert len(segments) == 0


def test_detect_voice_activity_torch_not_installed(preprocessor, temp_audio_dir):
    """Test VAD detection when torch is not installed."""
    audio_path = temp_audio_dir / "audio.wav"
    audio_path.write_bytes(b"dummy wav")

    with patch("builtins.__import__", side_effect=ImportError):
        with pytest.raises(PreprocessingError, match="torch and torchaudio required"):
            preprocessor._detect_voice_activity(audio_path)


def test_preprocess_full_pipeline(preprocessor, temp_audio_dir):
    """Test full preprocessing pipeline."""
    input_path = temp_audio_dir / "input.aac"
    output_dir = temp_audio_dir / "output"
    
    input_path.write_bytes(b"dummy aac")

    # Mock all steps
    with patch.object(preprocessor, "_convert_to_standard_format") as mock_convert:
        with patch.object(preprocessor, "_denoise_audio") as mock_denoise:
            with patch.object(
                preprocessor, "_detect_voice_activity",
                return_value=[{"start_ms": 0, "end_ms": 5000}]
            ) as mock_vad:
                # Create output file
                (output_dir / "preprocessed.wav").parent.mkdir(parents=True, exist_ok=True)
                (output_dir / "preprocessed.wav").write_bytes(b"preprocessed")
                
                result = preprocessor.preprocess(input_path, output_dir)

    # Verify all steps were called
    mock_convert.assert_called_once()
    mock_denoise.assert_called_once()
    mock_vad.assert_called_once()

    # Verify output
    assert "preprocessed_wav" in result
    assert "vad_segments" in result
    assert len(result["vad_segments"]) == 1
    assert (output_dir / "vad_segments.json").exists()


def test_is_standard_format_correct(preprocessor, temp_audio_dir):
    """Test checking if audio is in standard format."""
    audio_path = temp_audio_dir / "audio.wav"
    audio_path.write_bytes(b"dummy wav")

    with patch("subprocess.run") as mock_run:
        mock_result = MagicMock()
        mock_result.returncode = 0
        mock_result.stdout = json.dumps({
            "streams": [{
                "sample_rate": "16000",
                "channels": 1,
                "codec_name": "pcm_s16le"
            }]
        })
        mock_run.return_value = mock_result

        assert preprocessor._is_standard_format(audio_path) is True


def test_is_standard_format_wrong_extension(preprocessor, temp_audio_dir):
    """Test checking non-WAV file."""
    audio_path = temp_audio_dir / "audio.aac"
    audio_path.write_bytes(b"dummy aac")

    assert preprocessor._is_standard_format(audio_path) is False


def test_is_standard_format_wrong_sample_rate(preprocessor, temp_audio_dir):
    """Test checking WAV with wrong sample rate."""
    audio_path = temp_audio_dir / "audio.wav"
    audio_path.write_bytes(b"dummy wav")

    with patch("subprocess.run") as mock_run:
        mock_result = MagicMock()
        mock_result.returncode = 0
        mock_result.stdout = json.dumps({
            "streams": [{
                "sample_rate": "44100",
                "channels": 1,
                "codec_name": "pcm_s16le"
            }]
        })
        mock_run.return_value = mock_result

        assert preprocessor._is_standard_format(audio_path) is False
