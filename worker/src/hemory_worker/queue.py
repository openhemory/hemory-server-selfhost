"""Task queue and concurrency control for hemory-worker."""

from __future__ import annotations

import asyncio
import logging
import time
from dataclasses import dataclass, field
from typing import Callable, Coroutine, Optional

from hemory_worker.task_fetch.models import Task

logger = logging.getLogger(__name__)

# Retry delays in seconds (exponential backoff)
RETRY_DELAYS = [30, 120, 300]  # 30s, 2m, 5m
MAX_RETRIES = 3


@dataclass(order=True)
class PrioritizedTask:
    """Task wrapper with priority for queue ordering.

    Lower priority value = higher priority (processed first).
    """

    priority: float
    task: Task = field(compare=False)
    enqueued_at: float = field(compare=False, default_factory=time.time)
    retry_count: int = field(default=0, compare=False)


def compute_priority(task: Task) -> float:
    """Compute task priority. Lower value = higher priority.

    Priority factors (in order):
    1. Audio duration: shorter audio first (less wait time for user)
    2. Upload time: earlier uploads first (FIFO within same duration)
    """
    # Duration factor: shorter audio gets lower priority value
    duration_factor = task.total_duration_ms / 1000.0  # seconds

    # Time factor: earlier session_start_time gets lower value
    time_factor = 0.0
    if task.session_start_time:
        try:
            from datetime import datetime, timezone
            dt = datetime.fromisoformat(task.session_start_time.replace("Z", "+00:00"))
            time_factor = dt.timestamp()
        except Exception:
            time_factor = time.time()
    else:
        time_factor = time.time()

    # Combine: duration is primary, time is secondary (normalized)
    return duration_factor + (time_factor / 1e12)


class TaskQueue:
    """Priority task queue with concurrency control.

    Manages task scheduling, retry logic, and graceful shutdown.
    """

    def __init__(
        self,
        max_queue_size: int = 10,
        max_concurrent_tasks: int = 1,
        process_fn: Optional[Callable[[Task], Coroutine]] = None,
        on_task_failed: Optional[Callable[[Task, str], Coroutine]] = None,
        heartbeat_fn: Optional[Callable[[str], Coroutine]] = None,
        heartbeat_interval: int = 60,
        release_fn: Optional[Callable[[str], Coroutine]] = None,
    ):
        self.max_queue_size = max_queue_size
        self.max_concurrent_tasks = max_concurrent_tasks
        self.process_fn = process_fn
        self.on_task_failed = on_task_failed
        self.heartbeat_fn = heartbeat_fn
        self.heartbeat_interval = heartbeat_interval
        self.release_fn = release_fn

        # Internal state
        self._queue: asyncio.PriorityQueue[PrioritizedTask] = asyncio.PriorityQueue(
            maxsize=max_queue_size
        )
        self._active_tasks: dict[str, PrioritizedTask] = {}
        self._tracked_task_ids: set[str] = set()  # All tasks needing heartbeat
        self._workers: list[asyncio.Task] = []
        self._heartbeat_task: Optional[asyncio.Task] = None
        self._running = False
        self._shutting_down = False

        # Metrics
        self._tasks_completed = 0
        self._tasks_failed = 0
        self._tasks_retried = 0
        self._total_processing_time_ms = 0
        self._total_audio_duration_ms = 0
        self._start_time = 0.0

    @property
    def queue_size(self) -> int:
        """Current number of tasks in queue."""
        return self._queue.qsize()

    @property
    def is_full(self) -> bool:
        """Check if queue is full."""
        return self._queue.full()

    @property
    def active_count(self) -> int:
        """Number of currently processing tasks."""
        return len(self._active_tasks)

    @property
    def tasks_completed(self) -> int:
        return self._tasks_completed

    @property
    def tasks_failed(self) -> int:
        return self._tasks_failed

    @property
    def tasks_retried(self) -> int:
        return self._tasks_retried

    @property
    def is_shutting_down(self) -> bool:
        return self._shutting_down

    def enqueue(self, task: Task, retry_count: int = 0) -> bool:
        """Add a task to the queue.

        Args:
            task: Task to enqueue
            retry_count: Number of previous retries

        Returns:
            True if task was enqueued, False if queue is full
        """
        if self._shutting_down:
            logger.warning(f"Rejecting task {task.task_id}: shutting down")
            return False

        if self._queue.full():
            logger.warning(f"Queue full ({self.max_queue_size}), rejecting task {task.task_id}")
            return False

        priority = compute_priority(task)
        item = PrioritizedTask(
            priority=priority,
            enqueued_at=time.time(),
            retry_count=retry_count,
            task=task,
        )
        self._queue.put_nowait(item)
        self._tracked_task_ids.add(task.task_id)
        logger.info(
            f"Task enqueued: {task.task_id} (priority={priority:.2f}, retry={retry_count})"
        )
        return True

    async def start(self) -> None:
        """Start worker coroutines to process tasks."""
        if self._running:
            logger.warning("Task queue already running")
            return

        self._running = True
        self._start_time = time.time()

        # Start heartbeat background loop
        if self.heartbeat_fn:
            self._heartbeat_task = asyncio.create_task(self._heartbeat_loop())

        # Start worker coroutines
        for i in range(self.max_concurrent_tasks):
            worker = asyncio.create_task(self._worker_loop(i))
            self._workers.append(worker)

        logger.info(
            f"Task queue started ({self.max_concurrent_tasks} worker(s), "
            f"max_queue={self.max_queue_size})"
        )

    async def stop(self) -> None:
        """Stop the task queue, waiting for active tasks to complete."""
        if not self._running:
            return

        logger.info("Stopping task queue, waiting for active tasks to complete...")
        self._shutting_down = True

        # Wait for active tasks to complete (with timeout)
        max_wait = 5  # seconds
        start_wait = time.time()
        while self._active_tasks and (time.time() - start_wait) < max_wait:
            await asyncio.sleep(0.1)

        self._running = False

        # Cancel workers (they should be idle or draining by now)
        for worker in self._workers:
            worker.cancel()

        results = await asyncio.gather(*self._workers, return_exceptions=True)
        for r in results:
            if isinstance(r, Exception) and not isinstance(r, asyncio.CancelledError):
                logger.error(f"Worker error during shutdown: {r}")

        self._workers.clear()

        # Now that all workers have stopped, release any remaining active tasks
        if self._active_tasks and self.release_fn:
            for task_id in list(self._active_tasks.keys()):
                try:
                    await self.release_fn(task_id)
                    logger.info(f"Released active task on shutdown: {task_id}")
                except Exception as e:
                    logger.error(f"Failed to release task {task_id} on shutdown: {e}")

        # Release queued (not yet processing) tasks
        if self.release_fn:
            while not self._queue.empty():
                try:
                    item = self._queue.get_nowait()
                    await self.release_fn(item.task.task_id)
                    logger.info(f"Released queued task on shutdown: {item.task.task_id}")
                except asyncio.QueueEmpty:
                    break
                except Exception as e:
                    logger.error(f"Failed to release queued task on shutdown: {e}")

        # Cancel heartbeat loop
        if self._heartbeat_task:
            self._heartbeat_task.cancel()
            try:
                await self._heartbeat_task
            except asyncio.CancelledError:
                pass
            self._heartbeat_task = None

        self._tracked_task_ids.clear()
        logger.info("Task queue stopped")

    async def _heartbeat_loop(self) -> None:
        """Background loop to send heartbeats for all tracked (queued + active) tasks."""
        logger.debug("Queue heartbeat loop started")
        while True:
            try:
                await asyncio.sleep(self.heartbeat_interval)
                task_ids = list(self._tracked_task_ids)
                if not task_ids:
                    continue
                for task_id in task_ids:
                    try:
                        await self.heartbeat_fn(task_id)
                        logger.debug(f"Queue heartbeat sent for {task_id}")
                    except Exception as e:
                        logger.warning(f"Queue heartbeat failed for {task_id}: {e}")
            except asyncio.CancelledError:
                logger.debug("Queue heartbeat loop stopped")
                break
            except Exception as e:
                logger.error(f"Queue heartbeat loop error: {e}")

    async def _worker_loop(self, worker_idx: int) -> None:
        """Worker coroutine that processes tasks from the queue."""
        logger.debug(f"Worker {worker_idx} started")

        while self._running or not self._queue.empty():
            if self._shutting_down and self._queue.empty():
                break

            try:
                # Wait for a task with timeout (allows checking shutdown flag)
                try:
                    item = await asyncio.wait_for(self._queue.get(), timeout=1.0)
                except asyncio.TimeoutError:
                    continue

                task = item.task
                self._active_tasks[task.task_id] = item
                logger.info(
                    f"Worker {worker_idx} processing task: {task.task_id} "
                    f"(retry={item.retry_count})"
                )

                cancelled = False
                start_time = time.time()
                try:
                    if self.process_fn:
                        await self.process_fn(task)

                    elapsed_ms = int((time.time() - start_time) * 1000)
                    self._tasks_completed += 1
                    self._total_processing_time_ms += elapsed_ms
                    self._total_audio_duration_ms += task.total_duration_ms
                    self._tracked_task_ids.discard(task.task_id)
                    logger.info(
                        f"Task completed: {task.task_id} ({elapsed_ms}ms)"
                    )

                except asyncio.CancelledError:
                    # Leave task in _active_tasks so stop() can release it
                    cancelled = True
                    logger.info(f"Task cancelled during shutdown: {task.task_id}")
                    raise

                except Exception as e:
                    elapsed_ms = int((time.time() - start_time) * 1000)
                    logger.error(
                        f"Task failed: {task.task_id} ({elapsed_ms}ms): {e}",
                        exc_info=True,
                    )
                    await self._handle_task_failure(item, str(e))

                finally:
                    if not cancelled:
                        self._active_tasks.pop(task.task_id, None)
                    self._queue.task_done()

            except asyncio.CancelledError:
                break
            except Exception as e:
                logger.error(f"Worker {worker_idx} unexpected error: {e}", exc_info=True)

        logger.debug(f"Worker {worker_idx} stopped")

    async def _handle_task_failure(self, item: PrioritizedTask, error: str) -> None:
        """Handle a failed task - retry or mark as permanently failed."""
        task = item.task
        retry_count = item.retry_count + 1

        if retry_count > MAX_RETRIES:
            # Max retries exceeded - mark as permanently failed
            self._tasks_failed += 1
            logger.error(
                f"Task permanently failed after {MAX_RETRIES} retries: {task.task_id}"
            )
            if self.on_task_failed:
                try:
                    await self.on_task_failed(task, error)
                except Exception as e:
                    logger.error(f"Error in on_task_failed callback: {e}")
            # Untrack heartbeat only after fail report attempt
            self._tracked_task_ids.discard(task.task_id)
            return

        # Schedule retry with exponential backoff
        delay = RETRY_DELAYS[retry_count - 1] if retry_count <= len(RETRY_DELAYS) else RETRY_DELAYS[-1]
        self._tasks_retried += 1
        logger.info(
            f"Scheduling retry {retry_count}/{MAX_RETRIES} for task {task.task_id} "
            f"in {delay}s"
        )

        # Schedule delayed re-enqueue
        asyncio.create_task(self._delayed_enqueue(task, retry_count, delay))

    async def _delayed_enqueue(self, task: Task, retry_count: int, delay: float) -> None:
        """Re-enqueue a task after a delay."""
        await asyncio.sleep(delay)
        if not self._shutting_down:
            self.enqueue(task, retry_count=retry_count)

    def get_queue_info(self) -> list[dict]:
        """Get information about queued tasks."""
        # Note: PriorityQueue doesn't support iteration, so we return what we can
        return [
            {
                "task_id": item.task.task_id,
                "priority": item.priority,
                "retry_count": item.retry_count,
                "enqueued_at": item.enqueued_at,
            }
            for item in list(self._active_tasks.values())
        ]

    def get_current_tasks(self) -> list[dict]:
        """Get information about currently processing tasks."""
        now = time.time()
        return [
            {
                "task_id": item.task.task_id,
                "user_id": item.task.user_id,
                "base_name": item.task.base_name,
                "retry_count": item.retry_count,
                "processing_since": item.enqueued_at,
                "elapsed_seconds": int(now - item.enqueued_at),
            }
            for item in self._active_tasks.values()
        ]

    def get_metrics(self) -> dict:
        """Get queue metrics."""
        uptime = time.time() - self._start_time if self._start_time else 0
        avg_time = (
            self._total_processing_time_ms / self._tasks_completed
            if self._tasks_completed > 0
            else 0
        )
        return {
            "tasks_completed": self._tasks_completed,
            "tasks_failed": self._tasks_failed,
            "tasks_retried": self._tasks_retried,
            "avg_processing_time_ms": int(avg_time),
            "total_audio_duration_ms": self._total_audio_duration_ms,
            "queue_size": self.queue_size,
            "active_tasks": self.active_count,
            "uptime_seconds": int(uptime),
        }
