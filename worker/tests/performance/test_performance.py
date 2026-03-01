"""Performance benchmarks — preprocessing latency, memory, concurrency."""

import asyncio
import json
import os
import tempfile
import time
import tracemalloc
from pathlib import Path
from unittest.mock import AsyncMock, patch

import pytest

from hemory_worker.pipeline.preprocess import AudioPreprocessor
from hemory_worker.queue import TaskQueue
from hemory_worker.task_fetch.models import (
    AudioSegment,
    Task,
    TaskProcessingInfo,
    TaskStatus,
)

pytestmark = pytest.mark.performance


def _generate_silence_wav(path: Path, duration_s: float) -> Path:
    """Generate a silent WAV file using ffmpeg."""
    import subprocess

    output = path / f"silence_{duration_s}s.wav"
    subprocess.run(
        [
            "ffmpeg", "-y", "-f", "lavfi",
            "-i", f"anullsrc=r=16000:cl=mono",
            "-t", str(duration_s),
            output.as_posix(),
        ],
        capture_output=True,
        check=True,
    )
    return output


def _make_task(task_id: str = "user1/perf-test", duration_ms: int = 30000) -> Task:
    return Task(
        task_id=task_id,
        user_id="user1",
        base_name="perf-test",
        total_duration_ms=duration_ms,
        segment_count=1,
        processing=TaskProcessingInfo(
            status=TaskStatus.PROCESSING, worker_id="perf-worker"
        ),
        segments=[
            AudioSegment(
                segmentIndex=0,
                fileName="segment_0.aac",
                createdAt="2026-01-01T00:00:00Z",
                duration=duration_ms / 1000.0,
                fileSize=48000,
            )
        ],
    )


# --- 5.2 Single task preprocessing latency ---


@pytest.mark.parametrize("duration_s", [30, 300])
def test_preprocess_latency(duration_s, tmp_path):
    """Measure preprocessing latency for different audio durations."""
    audio_file = _generate_silence_wav(tmp_path, duration_s)
    preprocessor = AudioPreprocessor(denoise_enabled=False, vad_threshold=0.5)
    output_dir = tmp_path / "output"
    output_dir.mkdir()

    start = time.perf_counter()
    preprocessor.preprocess(audio_file, output_dir / "preprocessed")
    elapsed = time.perf_counter() - start

    result = {
        "test": "preprocess_latency",
        "audio_duration_s": duration_s,
        "elapsed_s": round(elapsed, 3),
        "realtime_factor": round(elapsed / duration_s, 4),
    }
    print(json.dumps(result, indent=2))
    assert elapsed < duration_s * 2, f"Preprocessing took longer than 2x realtime: {elapsed:.1f}s"


# --- 5.3 Memory peak measurement ---


def test_memory_peak(tmp_path):
    """Measure peak memory during preprocessing."""
    audio_file = _generate_silence_wav(tmp_path, 300)  # 5min
    preprocessor = AudioPreprocessor(denoise_enabled=False, vad_threshold=0.5)
    output_dir = tmp_path / "output"
    output_dir.mkdir()

    tracemalloc.start()
    preprocessor.preprocess(audio_file, output_dir / "preprocessed")
    _, peak = tracemalloc.get_traced_memory()
    tracemalloc.stop()

    peak_mb = peak / (1024 * 1024)
    result = {
        "test": "memory_peak",
        "audio_duration_s": 300,
        "peak_memory_mb": round(peak_mb, 2),
    }
    print(json.dumps(result, indent=2))
    assert peak_mb < 2048, f"Memory peak too high: {peak_mb:.1f} MB"


# --- 5.4 Concurrent throughput ---


@pytest.mark.asyncio
async def test_concurrent_throughput():
    """Measure throughput with N concurrent tasks."""
    n_tasks = 4
    process_time = 0.1  # Simulated processing time

    async def mock_process(task):
        await asyncio.sleep(process_time)

    queue = TaskQueue(
        max_queue_size=n_tasks + 2,
        max_concurrent_tasks=n_tasks,
        process_fn=mock_process,
        on_task_failed=AsyncMock(),
        heartbeat_fn=AsyncMock(return_value=True),
        heartbeat_interval=600,
    )

    await queue.start()
    start = time.perf_counter()

    for i in range(n_tasks):
        queue.enqueue(_make_task(task_id=f"user1/perf-{i}"))

    # Wait for all tasks to complete
    await asyncio.sleep(process_time * 2 + 0.5)
    elapsed = time.perf_counter() - start
    await queue.stop()

    result = {
        "test": "concurrent_throughput",
        "n_tasks": n_tasks,
        "max_concurrent": n_tasks,
        "total_elapsed_s": round(elapsed, 3),
        "avg_per_task_s": round(elapsed / n_tasks, 3),
    }
    print(json.dumps(result, indent=2))
    # With full concurrency, total time should be close to single task time
    assert elapsed < process_time * n_tasks, "No concurrency benefit detected"
