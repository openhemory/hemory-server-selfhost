"""Tests for task queue and concurrency control."""

import asyncio
import time
from unittest.mock import AsyncMock

import pytest

from hemory_worker.queue import (
    MAX_RETRIES,
    RETRY_DELAYS,
    PrioritizedTask,
    TaskQueue,
    compute_priority,
)
from hemory_worker.task_fetch.models import Task, TaskProcessingInfo, TaskStatus


def _make_task(
    task_id: str = "user1/20260220_140000",
    user_id: str = "user1",
    base_name: str = "20260220_140000",
    total_duration_ms: int = 60000,
    session_start_time: str = "2026-02-20T14:00:00Z",
) -> Task:
    """Create a test task."""
    return Task(
        task_id=task_id,
        user_id=user_id,
        base_name=base_name,
        total_duration_ms=total_duration_ms,
        session_start_time=session_start_time,
        segment_count=1,
        processing=TaskProcessingInfo(status=TaskStatus.PROCESSING),
    )


# --- Priority Tests ---


def test_compute_priority_shorter_audio_higher_priority():
    """Shorter audio should have lower priority value (higher priority)."""
    short_task = _make_task(total_duration_ms=30000, session_start_time="2026-02-20T14:00:00Z")
    long_task = _make_task(total_duration_ms=600000, session_start_time="2026-02-20T14:00:00Z")

    assert compute_priority(short_task) < compute_priority(long_task)


def test_compute_priority_earlier_upload_higher_priority():
    """Earlier upload should have lower priority value (higher priority)."""
    early_task = _make_task(
        total_duration_ms=60000, session_start_time="2026-02-20T10:00:00Z"
    )
    late_task = _make_task(
        total_duration_ms=60000, session_start_time="2026-02-20T18:00:00Z"
    )

    assert compute_priority(early_task) < compute_priority(late_task)


def test_compute_priority_duration_dominates_time():
    """Duration should be the primary factor over upload time."""
    short_late = _make_task(
        total_duration_ms=10000, session_start_time="2026-02-20T23:00:00Z"
    )
    long_early = _make_task(
        total_duration_ms=600000, session_start_time="2026-02-20T01:00:00Z"
    )

    assert compute_priority(short_late) < compute_priority(long_early)


# --- Queue Basic Operations ---


def test_enqueue_success():
    """Test enqueuing a task."""
    queue = TaskQueue(max_queue_size=5)
    task = _make_task()

    result = queue.enqueue(task)
    assert result is True
    assert queue.queue_size == 1


def test_enqueue_full_queue():
    """Test enqueuing when queue is full."""
    queue = TaskQueue(max_queue_size=2)

    task1 = _make_task(task_id="user1/20260220_140000")
    task2 = _make_task(task_id="user1/20260220_150000")
    task3 = _make_task(task_id="user1/20260220_160000")

    assert queue.enqueue(task1) is True
    assert queue.enqueue(task2) is True
    assert queue.enqueue(task3) is False
    assert queue.queue_size == 2


def test_enqueue_during_shutdown():
    """Test enqueuing is rejected during shutdown."""
    queue = TaskQueue(max_queue_size=5)
    queue._shutting_down = True

    task = _make_task()
    result = queue.enqueue(task)
    assert result is False


def test_enqueue_with_retry_count():
    """Test enqueuing with retry count."""
    queue = TaskQueue(max_queue_size=5)
    task = _make_task()

    result = queue.enqueue(task, retry_count=2)
    assert result is True
    assert queue.queue_size == 1


# --- Priority Queue Ordering ---


@pytest.mark.asyncio
async def test_queue_priority_ordering():
    """Test that tasks are dequeued in priority order."""
    queue = TaskQueue(max_queue_size=10)

    # Enqueue tasks with different durations
    long_task = _make_task(task_id="user1/long", total_duration_ms=600000)
    short_task = _make_task(task_id="user1/short", total_duration_ms=10000)
    medium_task = _make_task(task_id="user1/medium", total_duration_ms=120000)

    queue.enqueue(long_task)
    queue.enqueue(short_task)
    queue.enqueue(medium_task)

    # Dequeue should return in priority order (shortest first)
    item1 = await queue._queue.get()
    item2 = await queue._queue.get()
    item3 = await queue._queue.get()

    assert item1.task.task_id == "user1/short"
    assert item2.task.task_id == "user1/medium"
    assert item3.task.task_id == "user1/long"


# --- Worker Processing ---


@pytest.mark.asyncio
async def test_process_task_success():
    """Test successful task processing."""
    process_fn = AsyncMock()
    queue = TaskQueue(max_queue_size=5, max_concurrent_tasks=1, process_fn=process_fn)

    task = _make_task()
    queue.enqueue(task)

    await queue.start()
    # Give worker time to process
    await asyncio.sleep(0.2)
    await queue.stop()

    process_fn.assert_called_once_with(task)
    assert queue.tasks_completed == 1
    assert queue.tasks_failed == 0


@pytest.mark.asyncio
async def test_process_task_failure_triggers_retry():
    """Test that task failure triggers retry."""
    call_count = 0

    async def failing_process(task):
        nonlocal call_count
        call_count += 1
        if call_count <= 1:
            raise RuntimeError("Test failure")

    queue = TaskQueue(max_queue_size=5, max_concurrent_tasks=1, process_fn=failing_process)

    task = _make_task()
    queue.enqueue(task)

    await queue.start()
    # First attempt fails, retry scheduled after 30s
    await asyncio.sleep(0.3)

    assert call_count == 1
    assert queue.tasks_retried == 1

    await queue.stop()


@pytest.mark.asyncio
async def test_process_task_max_retries_exceeded():
    """Test that task is marked failed after max retries."""
    on_failed = AsyncMock()

    async def always_fail(task):
        raise RuntimeError("Always fails")

    queue = TaskQueue(
        max_queue_size=5,
        max_concurrent_tasks=1,
        process_fn=always_fail,
        on_task_failed=on_failed,
    )

    # Enqueue with retry_count already at MAX_RETRIES
    task = _make_task()
    queue.enqueue(task, retry_count=MAX_RETRIES)

    await queue.start()
    await asyncio.sleep(0.3)
    await queue.stop()

    # Should have called on_task_failed
    on_failed.assert_called_once()
    assert queue.tasks_failed == 1


# --- Concurrency Control ---


@pytest.mark.asyncio
async def test_concurrent_tasks():
    """Test that max_concurrent_tasks is respected."""
    active_count = 0
    max_active = 0

    async def slow_process(task):
        nonlocal active_count, max_active
        active_count += 1
        max_active = max(max_active, active_count)
        await asyncio.sleep(0.1)
        active_count -= 1

    queue = TaskQueue(max_queue_size=10, max_concurrent_tasks=2, process_fn=slow_process)

    # Enqueue 4 tasks
    for i in range(4):
        task = _make_task(task_id=f"user1/task_{i}")
        queue.enqueue(task)

    await queue.start()
    await asyncio.sleep(0.5)
    await queue.stop()

    # Max active should not exceed 2
    assert max_active <= 2
    assert queue.tasks_completed == 4


@pytest.mark.asyncio
async def test_single_concurrent_task():
    """Test single concurrency (default)."""
    active_count = 0
    max_active = 0

    async def slow_process(task):
        nonlocal active_count, max_active
        active_count += 1
        max_active = max(max_active, active_count)
        await asyncio.sleep(0.05)
        active_count -= 1

    queue = TaskQueue(max_queue_size=10, max_concurrent_tasks=1, process_fn=slow_process)

    for i in range(3):
        task = _make_task(task_id=f"user1/task_{i}")
        queue.enqueue(task)

    await queue.start()
    await asyncio.sleep(0.5)
    await queue.stop()

    assert max_active == 1
    assert queue.tasks_completed == 3


# --- Graceful Shutdown ---


@pytest.mark.asyncio
async def test_graceful_shutdown_completes_active_task():
    """Test that graceful shutdown waits for active task."""
    task_completed = False

    async def slow_process(task):
        nonlocal task_completed
        await asyncio.sleep(0.2)
        task_completed = True

    queue = TaskQueue(max_queue_size=5, max_concurrent_tasks=1, process_fn=slow_process)

    task = _make_task()
    queue.enqueue(task)

    await queue.start()
    await asyncio.sleep(0.05)  # Let worker pick up task

    # Initiate shutdown while task is processing
    queue._handle_shutdown_signal()
    assert queue.is_shutting_down is True

    await queue.stop()
    # Task should have completed before shutdown
    assert task_completed is True


@pytest.mark.asyncio
async def test_shutdown_rejects_new_tasks():
    """Test that new tasks are rejected during shutdown."""
    queue = TaskQueue(max_queue_size=5)
    queue._handle_shutdown_signal()

    task = _make_task()
    result = queue.enqueue(task)
    assert result is False


# --- Metrics ---


@pytest.mark.asyncio
async def test_metrics():
    """Test metrics collection."""
    process_fn = AsyncMock()
    queue = TaskQueue(max_queue_size=5, max_concurrent_tasks=1, process_fn=process_fn)

    task = _make_task(total_duration_ms=60000)
    queue.enqueue(task)

    await queue.start()
    await asyncio.sleep(0.2)
    await queue.stop()

    metrics = queue.get_metrics()
    assert metrics["tasks_completed"] == 1
    assert metrics["tasks_failed"] == 0
    assert metrics["tasks_retried"] == 0
    assert metrics["total_audio_duration_ms"] == 60000
    assert metrics["uptime_seconds"] >= 0
    assert metrics["queue_size"] == 0
    assert metrics["active_tasks"] == 0


def test_get_current_tasks_empty():
    """Test getting current tasks when none are processing."""
    queue = TaskQueue(max_queue_size=5)
    current = queue.get_current_tasks()
    assert current == []


def test_queue_properties():
    """Test queue property accessors."""
    queue = TaskQueue(max_queue_size=3, max_concurrent_tasks=2)

    assert queue.queue_size == 0
    assert queue.is_full is False
    assert queue.active_count == 0
    assert queue.is_shutting_down is False

    task = _make_task()
    queue.enqueue(task)
    assert queue.queue_size == 1
    assert queue.is_full is False
