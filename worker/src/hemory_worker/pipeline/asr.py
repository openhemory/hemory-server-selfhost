"""Preprocess ASR backend abstraction."""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Protocol


@dataclass
class ASRSegment:
    text: str
    start_ms: int
    end_ms: int


class PreprocessASRBackend(Protocol):
    name: str
    max_segment_duration: int  # seconds

    async def transcribe(self, audio_path: Path, language: str) -> list[ASRSegment]:
        """Transcribe a single audio segment, return timestamped text segments."""
        ...


def create_asr_backend(backend_name: str = "apple") -> PreprocessASRBackend:
    if backend_name == "apple":
        from hemory_worker.pipeline.asr_apple import AppleASRBackend
        return AppleASRBackend()
    raise ValueError(f"Unknown preprocess ASR backend: {backend_name}")
