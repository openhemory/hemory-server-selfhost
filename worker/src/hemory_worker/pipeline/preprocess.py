"""Audio preprocessing module - FFmpeg transcoding, denoising, VAD."""

from __future__ import annotations

import json
import logging
import subprocess
from pathlib import Path
from typing import Optional

logger = logging.getLogger(__name__)


class PreprocessingError(Exception):
    """Error during audio preprocessing."""
    pass


class AudioPreprocessor:
    """Handles audio preprocessing: format conversion, denoising, VAD."""

    def __init__(
        self,
        denoise_enabled: bool = True,
        vad_threshold: float = 0.5,
    ):
        """Initialize audio preprocessor.

        Args:
            denoise_enabled: Enable audio denoising
            vad_threshold: VAD detection threshold (0.0-1.0)
        """
        self.denoise_enabled = denoise_enabled
        self.vad_threshold = vad_threshold

    def preprocess(
        self,
        input_path: Path,
        output_dir: Path,
    ) -> dict:
        """Preprocess audio file.

        Args:
            input_path: Path to input audio file
            output_dir: Directory to save preprocessed outputs

        Returns:
            Dict with:
                - preprocessed_wav: Path to preprocessed WAV file
                - vad_segments: List of voice activity segments

        Raises:
            PreprocessingError: If preprocessing fails
        """
        output_dir.mkdir(parents=True, exist_ok=True)
        preprocessed_wav = output_dir / "preprocessed.wav"
        vad_segments_file = output_dir / "vad_segments.json"

        logger.info(f"Preprocessing audio: {input_path}")

        # Step 1: Convert to 16kHz mono WAV
        logger.debug("Step 1: Converting to 16kHz mono WAV")
        self._convert_to_standard_format(input_path, preprocessed_wav)

        # Step 2: Denoise (optional)
        if self.denoise_enabled:
            logger.debug("Step 2: Applying denoising")
            self._denoise_audio(preprocessed_wav)
        else:
            logger.debug("Step 2: Denoising disabled, skipping")

        # Step 3: VAD detection
        logger.debug("Step 3: Running VAD detection")
        vad_segments = self._detect_voice_activity(preprocessed_wav)

        # Save VAD segments
        with open(vad_segments_file, "w") as f:
            json.dump(vad_segments, f, indent=2)

        logger.info(
            f"Preprocessing complete: {len(vad_segments)} voice segment(s) detected"
        )

        return {
            "preprocessed_wav": str(preprocessed_wav),
            "vad_segments": vad_segments,
        }

    def _convert_to_standard_format(
        self, input_path: Path, output_path: Path
    ) -> None:
        """Convert audio to 16kHz mono WAV using FFmpeg.

        Args:
            input_path: Input audio file
            output_path: Output WAV file

        Raises:
            PreprocessingError: If conversion fails
        """
        if not input_path.exists():
            raise PreprocessingError(f"Input file not found: {input_path}")

        # Check if already in correct format
        if self._is_standard_format(input_path):
            logger.debug(f"Audio already in standard format, copying: {input_path}")
            import shutil
            shutil.copy(input_path, output_path)
            return

        # FFmpeg command: convert to 16kHz mono 16-bit PCM WAV
        cmd = [
            "ffmpeg",
            "-i", str(input_path),
            "-ar", "16000",  # Sample rate: 16kHz
            "-ac", "1",      # Channels: mono
            "-sample_fmt", "s16",  # 16-bit PCM
            "-y",            # Overwrite output
            str(output_path),
        ]

        try:
            result = subprocess.run(
                cmd,
                capture_output=True,
                text=True,
                timeout=300,  # 5 minutes timeout
            )
            if result.returncode != 0:
                raise PreprocessingError(
                    f"FFmpeg conversion failed: {result.stderr}"
                )
        except subprocess.TimeoutExpired:
            raise PreprocessingError("FFmpeg conversion timeout (5 minutes)")
        except FileNotFoundError:
            raise PreprocessingError(
                "FFmpeg not found. Please install FFmpeg: brew install ffmpeg"
            )

        # Verify output
        if not output_path.exists():
            raise PreprocessingError("FFmpeg did not produce output file")

        self._verify_audio_format(output_path)

    def _is_standard_format(self, audio_path: Path) -> bool:
        """Check if audio is already in standard format (16kHz mono WAV).

        Args:
            audio_path: Path to audio file

        Returns:
            True if already in standard format
        """
        if audio_path.suffix.lower() != ".wav":
            return False

        try:
            # Use ffprobe to check format
            cmd = [
                "ffprobe",
                "-v", "error",
                "-select_streams", "a:0",
                "-show_entries", "stream=sample_rate,channels,codec_name",
                "-of", "json",
                str(audio_path),
            ]
            result = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
            if result.returncode != 0:
                return False

            data = json.loads(result.stdout)
            stream = data.get("streams", [{}])[0]
            
            return (
                stream.get("sample_rate") == "16000"
                and stream.get("channels") == 1
                and stream.get("codec_name") == "pcm_s16le"
            )
        except Exception as e:
            logger.debug(f"Error checking audio format: {e}")
            return False

    def _verify_audio_format(self, audio_path: Path) -> None:
        """Verify audio file is in correct format.

        Args:
            audio_path: Path to audio file

        Raises:
            PreprocessingError: If format is incorrect
        """
        try:
            cmd = [
                "ffprobe",
                "-v", "error",
                "-select_streams", "a:0",
                "-show_entries", "stream=sample_rate,channels",
                "-of", "json",
                str(audio_path),
            ]
            result = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
            if result.returncode != 0:
                raise PreprocessingError(f"ffprobe failed: {result.stderr}")

            data = json.loads(result.stdout)
            stream = data.get("streams", [{}])[0]
            
            sample_rate = int(stream.get("sample_rate", 0))
            channels = int(stream.get("channels", 0))

            if sample_rate != 16000:
                raise PreprocessingError(
                    f"Invalid sample rate: {sample_rate}Hz (expected 16000Hz)"
                )
            if channels != 1:
                raise PreprocessingError(
                    f"Invalid channel count: {channels} (expected 1)"
                )

        except json.JSONDecodeError as e:
            raise PreprocessingError(f"Failed to parse ffprobe output: {e}")
        except subprocess.TimeoutExpired:
            raise PreprocessingError("ffprobe timeout")

    def _denoise_audio(self, audio_path: Path) -> None:
        """Apply denoising to audio file (in-place).

        Args:
            audio_path: Path to audio file (will be modified)

        Raises:
            PreprocessingError: If denoising fails
        """
        # Use FFmpeg's afftdn filter for denoising
        temp_output = audio_path.with_suffix(".denoised.wav")

        cmd = [
            "ffmpeg",
            "-i", str(audio_path),
            "-af", "afftdn=nf=-25",  # Noise floor reduction
            "-y",
            str(temp_output),
        ]

        try:
            result = subprocess.run(
                cmd,
                capture_output=True,
                text=True,
                timeout=300,
            )
            if result.returncode != 0:
                raise PreprocessingError(f"Denoising failed: {result.stderr}")

            # Replace original with denoised
            temp_output.replace(audio_path)

        except subprocess.TimeoutExpired:
            raise PreprocessingError("Denoising timeout (5 minutes)")

    def _detect_voice_activity(self, audio_path: Path) -> list[dict]:
        """Detect voice activity segments using Silero VAD.

        Args:
            audio_path: Path to audio file (16kHz mono WAV)

        Returns:
            List of segments: [{"start_ms": 0, "end_ms": 5000}, ...]

        Raises:
            PreprocessingError: If VAD detection fails
        """
        try:
            import torch
            import torchaudio
        except ImportError:
            raise PreprocessingError(
                "torch and torchaudio required for VAD. "
                "Install with: pip install torch torchaudio"
            )

        try:
            # Load Silero VAD model
            model, utils = torch.hub.load(
                repo_or_dir="snakers4/silero-vad",
                model="silero_vad",
                force_reload=False,
                onnx=False,
            )
            (get_speech_timestamps, _, _, _, _) = utils

            # Load audio
            wav, sr = torchaudio.load(str(audio_path))
            if sr != 16000:
                raise PreprocessingError(f"Expected 16kHz audio, got {sr}Hz")

            # Detect speech timestamps
            speech_timestamps = get_speech_timestamps(
                wav,
                model,
                threshold=self.vad_threshold,
                sampling_rate=16000,
            )

            # Convert to milliseconds
            segments = [
                {
                    "start_ms": int(ts["start"] / 16),  # samples to ms
                    "end_ms": int(ts["end"] / 16),
                }
                for ts in speech_timestamps
            ]

            if not segments:
                logger.warning("No voice activity detected (silent audio)")

            return segments

        except Exception as e:
            raise PreprocessingError(f"VAD detection failed: {e}")
