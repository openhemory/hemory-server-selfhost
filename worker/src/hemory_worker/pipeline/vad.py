"""VAD (Voice Activity Detection) engines.

Two implementations:
- SileroVAD: Neural network VAD using silero-vad package (default)
- FfmpegVAD: Energy-based silence detection using ffmpeg silencedetect filter
"""

from __future__ import annotations

import json
import logging
import subprocess
import wave
from pathlib import Path
from typing import NamedTuple, Protocol

import numpy as np

logger = logging.getLogger(__name__)


class VADSegment(NamedTuple):
    start_ms: int
    end_ms: int


class VADEngine(Protocol):
    def detect(self, wav_path: Path) -> list[VADSegment]:
        """Detect voice activity regions."""
        ...

    def segment_for_asr(self, wav_path: Path, max_duration: int) -> list[VADSegment]:
        """Split audio into segments suitable for ASR, respecting max_duration (seconds)."""
        ...


# ---------------------------------------------------------------------------
# Silero VAD (using official silero-vad package API)
# ---------------------------------------------------------------------------

class SileroVADOnnx:
    """Silero VAD wrapper using the official silero_vad package API."""

    SAMPLE_RATE = 16000

    def __init__(
        self,
        threshold: float = 0.5,
        neg_threshold: float = 0.35,
        min_speech_ms: int = 250,
        min_silence_ms: int = 100,
        speech_pad_ms: int = 30,
    ):
        self.threshold = threshold
        self.neg_threshold = neg_threshold
        self.min_speech_ms = min_speech_ms
        self.min_silence_ms = min_silence_ms
        self.speech_pad_ms = speech_pad_ms
        self._model = None

    def _load_model(self):
        if self._model is not None:
            return
        import silero_vad
        self._model = silero_vad.load_silero_vad(onnx=True)

    def _read_wav(self, wav_path: Path) -> np.ndarray:
        with wave.open(str(wav_path), "rb") as wf:
            assert wf.getnchannels() == 1, "WAV must be mono"
            assert wf.getframerate() == self.SAMPLE_RATE, f"WAV must be {self.SAMPLE_RATE}Hz"
            assert wf.getsampwidth() == 2, "WAV must be 16-bit"
            frames = wf.readframes(wf.getnframes())
        return np.frombuffer(frames, dtype=np.int16).astype(np.float32) / 32768.0

    def detect(self, wav_path: Path) -> list[VADSegment]:
        """Detect voice activity regions using silero_vad.get_speech_timestamps."""
        self._load_model()
        import torch
        import silero_vad

        audio = self._read_wav(wav_path)
        audio_tensor = torch.from_numpy(audio)

        timestamps = silero_vad.get_speech_timestamps(
            audio_tensor,
            self._model,
            threshold=self.threshold,
            neg_threshold=self.neg_threshold,
            sampling_rate=self.SAMPLE_RATE,
            min_speech_duration_ms=self.min_speech_ms,
            min_silence_duration_ms=self.min_silence_ms,
            speech_pad_ms=self.speech_pad_ms,
        )

        result = []
        for ts in timestamps:
            start_ms = int(ts["start"] * 1000 / self.SAMPLE_RATE)
            end_ms = int(ts["end"] * 1000 / self.SAMPLE_RATE)
            result.append(VADSegment(start_ms, end_ms))

        logger.info(f"Silero VAD detected {len(result)} speech region(s) in {wav_path.name}")
        return result

    def segment_for_asr(self, wav_path: Path, max_duration: int) -> list[VADSegment]:
        """Greedily merge speech regions into segments up to max_duration - 5s."""
        regions = self.detect(wav_path)
        if not regions:
            return []
        return _merge_regions_greedy(regions, max_duration)


# ---------------------------------------------------------------------------
# ffmpeg silencedetect VAD
# ---------------------------------------------------------------------------

class FfmpegVAD:
    """VAD using ffmpeg silencedetect filter (zero extra dependencies)."""

    def __init__(
        self,
        silence_thresh_db: int = -20,
        min_silence_duration: float = 0.3,
    ):
        self.silence_thresh_db = silence_thresh_db
        self.min_silence_duration = min_silence_duration

    def _get_duration(self, wav_path: Path) -> float:
        cmd = [
            "ffprobe", "-v", "error",
            "-show_entries", "format=duration",
            "-of", "json", str(wav_path),
        ]
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
        if result.returncode != 0:
            raise RuntimeError(f"ffprobe failed: {result.stderr}")
        data = json.loads(result.stdout)
        return float(data["format"]["duration"])

    def _detect_silences(self, wav_path: Path) -> list[tuple[float, float]]:
        """Return list of (silence_start, silence_end) in seconds."""
        cmd = [
            "ffmpeg", "-i", str(wav_path),
            "-af", f"silencedetect=noise={self.silence_thresh_db}dB:d={self.min_silence_duration}",
            "-f", "null", "-",
        ]
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=300)
        stderr = result.stderr

        silences = []
        starts = []
        for line in stderr.splitlines():
            if "silence_start:" in line:
                val = line.split("silence_start:")[1].strip().split()[0]
                starts.append(float(val))
            elif "silence_end:" in line:
                val = line.split("silence_end:")[1].strip().split()[0]
                if starts:
                    silences.append((starts.pop(0), float(val)))
        return silences

    def detect(self, wav_path: Path) -> list[VADSegment]:
        """Invert silences to get speech regions."""
        duration = self._get_duration(wav_path)
        silences = self._detect_silences(wav_path)

        speech_regions = []
        pos = 0.0
        for sil_start, sil_end in silences:
            if sil_start > pos:
                speech_regions.append(VADSegment(
                    start_ms=int(pos * 1000),
                    end_ms=int(sil_start * 1000),
                ))
            pos = sil_end
        if pos < duration:
            speech_regions.append(VADSegment(
                start_ms=int(pos * 1000),
                end_ms=int(duration * 1000),
            ))

        logger.info(f"ffmpeg VAD detected {len(speech_regions)} speech region(s) in {wav_path.name}")
        return speech_regions

    def segment_for_asr(self, wav_path: Path, max_duration: int) -> list[VADSegment]:
        """Split at silence midpoints, greedy pick farthest within 10s~(max-5s)."""
        duration = self._get_duration(wav_path)
        silences = self._detect_silences(wav_path)
        max_seg = max_duration - 5.0

        candidates = [(s + e) / 2.0 for s, e in silences]

        segments = []
        pos = 0.0
        while pos < duration:
            remaining = duration - pos
            if remaining <= max_seg:
                segments.append(VADSegment(
                    start_ms=int(pos * 1000),
                    end_ms=int(duration * 1000),
                ))
                break

            valid = [c for c in candidates if pos + 10.0 < c <= pos + max_seg]
            if valid:
                cut = valid[-1]
            else:
                cut = pos + max_seg

            segments.append(VADSegment(
                start_ms=int(pos * 1000),
                end_ms=int(cut * 1000),
            ))
            pos = cut

        logger.info(f"ffmpeg VAD produced {len(segments)} ASR segment(s) for {wav_path.name}")
        return segments


# ---------------------------------------------------------------------------
# Shared helpers
# ---------------------------------------------------------------------------

def _merge_regions_greedy(
    regions: list[VADSegment], max_duration: int
) -> list[VADSegment]:
    """Merge speech regions greedily into segments up to (max_duration - 5) seconds."""
    max_ms = (max_duration - 5) * 1000
    segments: list[VADSegment] = []
    seg_start = regions[0].start_ms
    seg_end = regions[0].end_ms

    for region in regions[1:]:
        if region.end_ms - seg_start <= max_ms:
            seg_end = region.end_ms
        else:
            segments.append(VADSegment(seg_start, seg_end))
            seg_start = region.start_ms
            seg_end = region.end_ms

    segments.append(VADSegment(seg_start, seg_end))

    # Hard-cut any segments still exceeding max_duration
    final = []
    hard_max_ms = max_duration * 1000
    for seg in segments:
        if seg.end_ms - seg.start_ms <= hard_max_ms:
            final.append(seg)
        else:
            pos = seg.start_ms
            while pos < seg.end_ms:
                end = min(pos + hard_max_ms, seg.end_ms)
                final.append(VADSegment(pos, end))
                pos = end

    return final


# ---------------------------------------------------------------------------
# Factory
# ---------------------------------------------------------------------------

def create_vad_engine(vad_engine: str = "silero", vad_threshold: float = 0.5) -> VADEngine:
    if vad_engine == "silero":
        return SileroVADOnnx(threshold=vad_threshold)
    elif vad_engine == "ffmpeg":
        return FfmpegVAD()
    else:
        raise ValueError(f"Unknown VAD engine: {vad_engine}")
