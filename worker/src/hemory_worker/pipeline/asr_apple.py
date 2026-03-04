"""Apple SFSpeechRecognizer preprocess ASR backend.

Uses PyObjC to bridge macOS Speech.framework. Each recognition runs in its
own spawned subprocess to keep the ObjC runtime isolated and avoid state
accumulation across calls.
"""

from __future__ import annotations

import asyncio
import logging
import multiprocessing
import os
import subprocess
from pathlib import Path
from typing import Optional

from hemory_worker.pipeline.asr import ASRSegment

logger = logging.getLogger(__name__)


class AppleASRBackend:
    name: str = "apple"
    max_segment_duration: int = 60  # Apple SFSpeechRecognizer limit

    async def transcribe(self, audio_path: Path, language: str) -> list[ASRSegment]:
        """Transcribe audio via Apple SFSpeechRecognizer in a one-shot subprocess."""
        loop = asyncio.get_event_loop()
        result_json = await loop.run_in_executor(
            None, _recognize_in_subprocess, str(audio_path), language,
        )
        return [
            ASRSegment(text=seg["text"], start_ms=seg["start_ms"], end_ms=seg["end_ms"])
            for seg in result_json
        ]

    def close(self):
        pass


# ---------------------------------------------------------------------------
# Subprocess entry point — spawned per call for clean ObjC runtime
# ---------------------------------------------------------------------------

def _recognize_in_subprocess(audio_path_str: str, language: str) -> list[dict]:
    """Spawn a fresh process and run recognition there."""
    ctx = multiprocessing.get_context("spawn")
    result_queue: multiprocessing.Queue = ctx.Queue()
    p = ctx.Process(
        target=_subprocess_worker,
        args=(audio_path_str, language, result_queue),
    )
    p.start()
    p.join(timeout=300)  # 5-min hard limit
    if p.is_alive():
        p.terminate()
        p.join(5)
        logger.warning("Apple ASR subprocess timed out (300s)")
        return []
    if p.exitcode != 0:
        logger.warning(f"Apple ASR subprocess exited with code {p.exitcode}")
        return []
    if result_queue.empty():
        return []
    return result_queue.get_nowait()


def _subprocess_worker(
    audio_path_str: str, language: str, result_queue: multiprocessing.Queue
) -> None:
    """Actual work inside the spawned process."""
    try:
        import objc  # noqa: F401
        from Foundation import NSURL, NSDate, NSRunLoop
        from Speech import (
            SFSpeechRecognizer,
            SFSpeechURLRecognitionRequest,
        )
    except ImportError:
        return

    audio_path = Path(audio_path_str)
    if not audio_path.exists():
        return

    wav_path = _ensure_wav(audio_path)
    try:
        result = _run_recognition(
            SFSpeechRecognizer,
            SFSpeechURLRecognitionRequest,
            NSURL, NSRunLoop, NSDate,
            wav_path, language,
        )
        result_queue.put(result)
    finally:
        if wav_path != audio_path and wav_path.exists():
            wav_path.unlink()


def _run_recognition(
    SFSpeechRecognizer,
    SFSpeechURLRecognitionRequest,
    NSURL, NSRunLoop, NSDate,
    wav_path: Path,
    language: str,
) -> list[dict]:
    """Run SFSpeechRecognizer with on-device-first fallback strategy."""
    from Foundation import NSLocale

    locale = NSLocale.alloc().initWithLocaleIdentifier_(
        language if language and language != "auto" else "zh-CN"
    )
    recognizer = SFSpeechRecognizer.alloc().initWithLocale_(locale)

    if recognizer is None or not recognizer.isAvailable():
        logger.warning("SFSpeechRecognizer not available")
        return []

    abs_path = os.path.abspath(str(wav_path))
    url = NSURL.fileURLWithPath_(abs_path)

    # On-device with retries and exponential backoff
    if recognizer.supportsOnDeviceRecognition():
        for attempt in range(3):
            recog_result, err = _do_recognize(
                recognizer, SFSpeechURLRecognitionRequest,
                url, NSRunLoop, NSDate, require_on_device=True,
            )
            if recog_result is not None:
                segments = _extract_segments(recog_result)
                if segments:
                    return segments
            backoff = [1.0, 2.0, 4.0][attempt]
            logger.debug(f"On-device attempt {attempt+1} empty ({err}), retrying in {backoff}s...")
            import time
            time.sleep(backoff)

    # Fallback to server with retry
    for attempt in range(2):
        recog_result, err = _do_recognize(
            recognizer, SFSpeechURLRecognitionRequest,
            url, NSRunLoop, NSDate, require_on_device=False,
        )
        if recog_result is not None:
            segments = _extract_segments(recog_result)
            if segments:
                return segments
        if attempt == 0:
            import time
            logger.debug(f"Server attempt 1 empty ({err}), retrying in 2s...")
            time.sleep(2.0)

    if err:
        logger.warning(f"Apple ASR error: {err}")
    return []


def _do_recognize(
    recognizer,
    SFSpeechURLRecognitionRequest,
    url,
    NSRunLoop, NSDate,
    require_on_device: bool,
) -> tuple[Optional[object], Optional[str]]:
    """Execute recognition with a fresh request. Returns (result, error_str).

    Uses 120s timeout; if exceeded, returns the best partial result collected
    so far rather than discarding it.
    """
    import time as _time

    request = SFSpeechURLRecognitionRequest.alloc().initWithURL_(url)
    request.setShouldReportPartialResults_(True)
    if require_on_device:
        request.setRequiresOnDeviceRecognition_(True)

    state = {"done": False, "result": None, "partial": None, "error": None}

    def handler(result, error):
        if result is not None:
            state["partial"] = result
            if result.isFinal():
                state["result"] = result
                state["done"] = True
        if error is not None:
            state["error"] = str(error)
            if not state["done"]:
                state["done"] = True

    recognizer.recognitionTaskWithRequest_resultHandler_(request, handler)

    loop = NSRunLoop.currentRunLoop()
    deadline = _time.monotonic() + 120
    while not state["done"]:
        loop.runUntilDate_(NSDate.dateWithTimeIntervalSinceNow_(0.1))
        if _time.monotonic() > deadline:
            logger.warning("Apple ASR recognition timed out (120s), using partial result")
            break

    best = state["result"] or state["partial"]
    return best, state["error"]


def _extract_segments(result) -> list[dict]:
    """Extract timestamped text segments from SFSpeechRecognitionResult.

    Apple SFSpeechRecognizer returns word-level segments. We merge consecutive
    words into sentence-level segments using pause gaps (>700ms) as boundaries.
    """
    best = result.bestTranscription()
    if best is None:
        return []

    full_segments = best.segments()
    if full_segments is None or len(full_segments) == 0:
        text = str(best.formattedString())
        if text.strip():
            return [{"text": text.strip(), "start_ms": 0, "end_ms": 0}]
        return []

    # Collect word-level entries
    words = []
    for seg in full_segments:
        text = str(seg.substring()).strip()
        if not text:
            continue
        start_ms = int(seg.timestamp() * 1000)
        end_ms = int((seg.timestamp() + seg.duration()) * 1000)
        words.append({"text": text, "start_ms": start_ms, "end_ms": end_ms})

    if not words:
        return []

    # Merge words into sentences by pause gap
    PAUSE_THRESHOLD_MS = 700
    merged = []
    cur_text = words[0]["text"]
    cur_start = words[0]["start_ms"]
    cur_end = words[0]["end_ms"]

    for w in words[1:]:
        gap = w["start_ms"] - cur_end
        if gap >= PAUSE_THRESHOLD_MS:
            merged.append({"text": cur_text, "start_ms": cur_start, "end_ms": cur_end})
            cur_text = w["text"]
            cur_start = w["start_ms"]
            cur_end = w["end_ms"]
        else:
            cur_text += " " + w["text"]
            cur_end = w["end_ms"]

    merged.append({"text": cur_text, "start_ms": cur_start, "end_ms": cur_end})
    return merged


def _ensure_wav(audio_path: Path) -> Path:
    """Convert to 16kHz mono WAV if not already."""
    if audio_path.suffix.lower() == ".wav":
        return audio_path

    wav_path = audio_path.with_suffix(".tmp.wav")
    cmd = [
        "ffmpeg", "-y", "-i", str(audio_path),
        "-ar", "16000", "-ac", "1", "-sample_fmt", "s16",
        str(wav_path),
    ]
    result = subprocess.run(cmd, capture_output=True, text=True, timeout=300)
    if result.returncode != 0:
        raise RuntimeError(f"ffmpeg conversion failed: {result.stderr}")
    return wav_path


def extract_segment_audio(
    source_wav: Path, start_ms: int, end_ms: int, output_path: Path
) -> Path:
    """Extract a time range from a WAV file using ffmpeg."""
    start_sec = start_ms / 1000.0
    duration_sec = (end_ms - start_ms) / 1000.0
    cmd = [
        "ffmpeg", "-y",
        "-i", str(source_wav),
        "-ss", f"{start_sec:.3f}",
        "-t", f"{duration_sec:.3f}",
        "-ar", "16000", "-ac", "1", "-sample_fmt", "s16",
        str(output_path),
    ]
    result = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    if result.returncode != 0:
        raise RuntimeError(f"ffmpeg segment extraction failed: {result.stderr}")
    return output_path


def offset_asr_segments(
    segments: list[ASRSegment], offset_ms: int
) -> list[ASRSegment]:
    """Shift all segment timestamps by offset_ms."""
    return [
        ASRSegment(
            text=seg.text,
            start_ms=seg.start_ms + offset_ms,
            end_ms=seg.end_ms + offset_ms,
        )
        for seg in segments
    ]
