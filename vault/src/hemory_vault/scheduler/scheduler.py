"""Task scheduler core — orchestrates task lifecycle."""

from __future__ import annotations

import asyncio
import json
import logging
import re
import sqlite3
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path

from hemory_vault.config import VaultConfig
from hemory_vault.scheduler import db as task_db
from hemory_vault.scheduler.models import (
    Task,
    TaskPriority,
    TaskStatus,
    TaskSubmitRequest,
)
from hemory_vault.scheduler.profiles import TASK_TYPE_REGISTRY, profile_rank
from hemory_vault.scheduler.worker_pool import WorkerPool

logger = logging.getLogger(__name__)

_PRIORITY_MAP: dict[str, int] = {
    "urgent": TaskPriority.URGENT,
    "high": TaskPriority.HIGH,
    "normal": TaskPriority.NORMAL,
    "low": TaskPriority.LOW,
}


class TaskScheduler:
    def __init__(self, conn: sqlite3.Connection, pool: WorkerPool, config: VaultConfig):
        self._conn = conn
        self._pool = pool
        self._config = config
        self._cleanup_task: asyncio.Task | None = None
        self._running = False

    # --- Submit ---

    async def submit_task(self, req: TaskSubmitRequest, user_id: str) -> Task:
        task_config = TASK_TYPE_REGISTRY.get(req.type)
        if task_config is None:
            raise ValueError(f"Unknown task type: {req.type}")

        if task_config.mode == "sync":
            return await self._execute_sync(req, user_id)

        active = await asyncio.to_thread(
            task_db.count_active_tasks_for_user, self._conn, user_id,
        )
        if active >= self._config.max_tasks_per_user:
            raise PermissionError(
                f"User {user_id[:10]}… has {active} active tasks "
                f"(limit: {self._config.max_tasks_per_user})"
            )

        return await self._enqueue_async(req, user_id, task_config)

    async def _execute_sync(self, req: TaskSubmitRequest, user_id: str) -> Task:
        task_id = str(uuid.uuid4())
        now = datetime.now(timezone.utc)
        # Sync tasks are executed in-process; placeholder result
        task = Task(
            task_id=task_id,
            type=req.type,
            user_id=user_id,
            status=TaskStatus.COMPLETED,
            priority=_PRIORITY_MAP.get(req.priority, TaskPriority.NORMAL),
            params=req.params,
            result={"message": f"Sync task '{req.type}' executed"},
            created_at=now,
            completed_at=now,
            updated_at=now,
        )
        await asyncio.to_thread(task_db.insert_task, self._conn, task)
        return task

    async def _enqueue_async(self, req: TaskSubmitRequest, user_id: str, task_config) -> Task:
        task_id = str(uuid.uuid4())
        now = datetime.now(timezone.utc)
        priority = _PRIORITY_MAP.get(req.priority, TaskPriority.NORMAL)

        resource_req = {
            "min_profile": task_config.min_profile,
            "min_profile_rank": profile_rank(task_config.min_profile),
            "preferred_profile": task_config.preferred_profile,
            "fallback_to_cpu": task_config.fallback_to_cpu,
        }

        task = Task(
            task_id=task_id,
            type=req.type,
            user_id=user_id,
            status=TaskStatus.QUEUED,
            priority=priority,
            params=req.params,
            resource_requirement=resource_req,
            created_at=now,
            updated_at=now,
        )
        await asyncio.to_thread(task_db.insert_task, self._conn, task)
        logger.info("Task enqueued: %s type=%s user=%s", task_id, req.type, user_id[:10])
        return task

    # --- Assign ---

    async def assign_next(self, worker_id: str, capabilities: list[str]) -> Task | None:
        worker = self._pool.get(worker_id)
        if worker is None:
            raise LookupError(f"Worker {worker_id} not registered")
        if worker.available_slots <= 0:
            return None

        worker_rank = profile_rank(worker.resource_profile)
        task = await asyncio.to_thread(
            task_db.assign_next_task, self._conn, worker_id, capabilities, worker_rank,
        )
        if task:
            self._pool.consume_slot(worker_id, task.task_id)
            logger.info("Task %s assigned to worker %s", task.task_id, worker_id)
        return task

    # --- Progress ---

    async def update_progress(
        self, task_id: str, worker_id: str, progress: float, step: str | None = None,
    ) -> bool:
        task = await asyncio.to_thread(task_db.get_task, self._conn, task_id)
        if task is None:
            return False
        if task.worker_id != worker_id:
            raise PermissionError(f"Worker {worker_id} does not own task {task_id}")

        return await asyncio.to_thread(
            task_db.update_task_status, self._conn, task_id, TaskStatus.PROCESSING,
            progress=progress, step=step,
        )

    # --- Complete ---

    async def complete_task(
        self, task_id: str, worker_id: str, result: dict | None = None,
    ) -> bool:
        task = await asyncio.to_thread(task_db.get_task, self._conn, task_id)
        if task is None:
            return False
        if task.worker_id != worker_id:
            raise PermissionError(f"Worker {worker_id} does not own task {task_id}")

        ok = await asyncio.to_thread(
            task_db.update_task_status, self._conn, task_id, TaskStatus.COMPLETED,
            result=result, progress=1.0,
        )
        if ok:
            self._pool.release_slot(worker_id, task_id)
            logger.info("Task %s completed by worker %s", task_id, worker_id)
        return ok

    # --- Fail ---

    async def fail_task(
        self, task_id: str, worker_id: str, error: str, retryable: bool = True,
    ) -> bool:
        task = await asyncio.to_thread(task_db.get_task, self._conn, task_id)
        if task is None:
            return False
        if task.worker_id != worker_id:
            raise PermissionError(f"Worker {worker_id} does not own task {task_id}")

        self._pool.release_slot(worker_id, task_id)

        if retryable and task.retry_count < task.max_retries:
            ok = await asyncio.to_thread(
                task_db.update_task_status, self._conn, task_id, TaskStatus.QUEUED,
                worker_id="", error=error, increment_retry=True,
            )
            logger.warning("Task %s failed (retry %d/%d): %s",
                           task_id, task.retry_count + 1, task.max_retries, error)
        else:
            ok = await asyncio.to_thread(
                task_db.update_task_status, self._conn, task_id, TaskStatus.FAILED,
                error=error,
            )
            logger.error("Task %s failed permanently: %s", task_id, error)
        return ok

    # --- Cancel ---

    async def cancel_task(self, task_id: str, user_id: str) -> bool:
        task = await asyncio.to_thread(task_db.get_task, self._conn, task_id)
        if task is None:
            raise LookupError(f"Task {task_id} not found")
        if task.user_id != user_id:
            raise PermissionError("Cannot cancel another user's task")
        if task.status in (TaskStatus.COMPLETED, TaskStatus.FAILED, TaskStatus.CANCELLED):
            raise ValueError(f"Task already in terminal state: {task.status.value}")

        ok = await asyncio.to_thread(
            task_db.update_task_status, self._conn, task_id, TaskStatus.CANCELLED,
        )
        if ok and task.worker_id:
            self._pool.release_slot(task.worker_id, task_id)
            logger.info("Task %s cancelled (was on worker %s)", task_id, task.worker_id)
        return ok

    # --- Cleanup ---

    async def start_cleanup(self, interval_s: float = 60.0) -> None:
        self._running = True
        self._cleanup_task = asyncio.create_task(self._cleanup_loop(interval_s))

    async def stop_cleanup(self) -> None:
        self._running = False
        if self._cleanup_task:
            self._cleanup_task.cancel()
            try:
                await self._cleanup_task
            except asyncio.CancelledError:
                pass

    async def _cleanup_loop(self, interval_s: float) -> None:
        while self._running:
            try:
                await asyncio.sleep(interval_s)
                if not self._running:
                    break
                await self.cleanup_stale()
            except asyncio.CancelledError:
                break
            except Exception as e:
                logger.error("Cleanup loop error: %s", e)

    async def cleanup_stale(self) -> None:
        # 1. Check stale workers
        stale_worker_ids = self._pool.check_stale_workers()
        for wid in stale_worker_ids:
            await self._requeue_worker_tasks(wid)

        # 2. Check assignment timeout
        timeout = timedelta(seconds=self._config.task_assignment_timeout_s)
        cutoff = (datetime.now(timezone.utc) - timeout).isoformat()
        assigned = await asyncio.to_thread(
            task_db.list_tasks_by_status, self._conn, TaskStatus.ASSIGNED.value,
        )
        for task in assigned:
            if task.assigned_at and task.assigned_at.isoformat() < cutoff:
                if task.retry_count < task.max_retries:
                    await asyncio.to_thread(
                        task_db.update_task_status, self._conn, task.task_id,
                        TaskStatus.QUEUED, worker_id="", increment_retry=True,
                    )
                    logger.warning("Task %s assignment timeout, re-queued", task.task_id)
                else:
                    await asyncio.to_thread(
                        task_db.update_task_status, self._conn, task.task_id,
                        TaskStatus.FAILED, error="Max retries exceeded",
                    )
                    logger.error("Task %s assignment timeout, max retries exceeded", task.task_id)

    async def _requeue_worker_tasks(self, worker_id: str) -> None:
        assigned = await asyncio.to_thread(
            task_db.list_tasks_by_status, self._conn, TaskStatus.ASSIGNED.value,
        )
        processing = await asyncio.to_thread(
            task_db.list_tasks_by_status, self._conn, TaskStatus.PROCESSING.value,
        )
        for task in [*assigned, *processing]:
            if task.worker_id != worker_id:
                continue
            if task.retry_count < task.max_retries:
                await asyncio.to_thread(
                    task_db.update_task_status, self._conn, task.task_id,
                    TaskStatus.QUEUED, worker_id="", increment_retry=True,
                )
                logger.warning("Task %s re-queued (worker %s offline)", task.task_id, worker_id)
            else:
                await asyncio.to_thread(
                    task_db.update_task_status, self._conn, task.task_id,
                    TaskStatus.FAILED, error=f"Worker {worker_id} offline, max retries exceeded",
                )

    # --- Query helpers ---

    async def get_task(self, task_id: str) -> Task | None:
        return await asyncio.to_thread(task_db.get_task, self._conn, task_id)

    async def list_tasks(
        self, user_id: str, *, status: str | None = None, limit: int = 20, offset: int = 0,
    ) -> tuple[list[Task], int]:
        return await asyncio.to_thread(
            task_db.list_tasks_by_user, self._conn, user_id,
            status=status, limit=limit, offset=offset,
        )

    # --- Bootstrap ---

    async def bootstrap(self, vault_data_path: Path) -> int:
        """Scan filesystem for pending audio tasks and import into tasks.db."""
        return await asyncio.to_thread(self._bootstrap_sync, vault_data_path)

    def _bootstrap_sync(self, vault_data_path: Path) -> int:
        if not vault_data_path.exists():
            return 0

        imported = 0
        for user_dir in sorted(vault_data_path.iterdir()):
            if not user_dir.is_dir() or user_dir.name.startswith("."):
                continue
            audio_base = user_dir / "audio"
            if not audio_base.exists():
                continue
            imported += self._scan_user_audio(user_dir.name, audio_base)

        if imported:
            logger.info("Bootstrap: imported %d pending tasks from filesystem", imported)
        return imported

    def _scan_user_audio(self, user_id: str, audio_base: Path) -> int:
        imported = 0
        for sub in sorted(audio_base.iterdir()):
            if not sub.is_dir():
                continue
            if re.fullmatch(r"\d{4}", sub.name):
                for date_dir in sorted(sub.iterdir()):
                    if date_dir.is_dir():
                        imported += self._scan_json_dir(user_id, date_dir)
            elif re.fullmatch(r"\d{6}", sub.name):
                imported += self._scan_json_dir(user_id, sub)
        return imported

    def _scan_json_dir(self, user_id: str, directory: Path) -> int:
        imported = 0
        for json_file in directory.glob("*.json"):
            try:
                meta = json.loads(json_file.read_text(encoding="utf-8"))
                processing = meta.get("processing", {})
                status = processing.get("status", "pending")
                if status != "pending":
                    continue

                base_name = json_file.stem
                task_id = f"{user_id}/{base_name}"

                existing = task_db.get_task(self._conn, task_id)
                if existing:
                    continue

                segments = meta.get("segments", [])
                total_duration_ms = sum(
                    (s.get("duration") or 0) * 1000 for s in segments
                )

                task_config = TASK_TYPE_REGISTRY.get("transcription")
                resource_req = None
                if task_config:
                    resource_req = {
                        "min_profile": task_config.min_profile,
                        "min_profile_rank": profile_rank(task_config.min_profile),
                        "preferred_profile": task_config.preferred_profile,
                        "fallback_to_cpu": task_config.fallback_to_cpu,
                    }

                task = Task(
                    task_id=task_id,
                    type="transcription",
                    user_id=user_id,
                    status=TaskStatus.QUEUED,
                    priority=TaskPriority.NORMAL,
                    params={
                        "base_name": base_name,
                        "total_duration_ms": total_duration_ms,
                        "segment_count": len(segments),
                    },
                    resource_requirement=resource_req,
                    created_at=datetime.now(timezone.utc),
                )
                task_db.insert_task(self._conn, task)
                imported += 1
            except Exception as e:
                logger.warning("Bootstrap: failed to import %s: %s", json_file, e)
        return imported
