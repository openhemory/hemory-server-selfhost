"""In-memory Worker pool with periodic DB sync."""

from __future__ import annotations

import asyncio
import logging
import sqlite3
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone

from hemory_vault.scheduler import db as task_db
from hemory_vault.scheduler.models import (
    HardwareInfo,
    Worker,
    WorkerRegistration,
    WorkerStatus,
)

logger = logging.getLogger(__name__)


@dataclass
class WorkerState:
    worker_id: str
    resource_profile: str
    capabilities: list[str]
    max_concurrent_tasks: int
    available_slots: int
    hardware: HardwareInfo
    status: WorkerStatus = WorkerStatus.IDLE
    last_heartbeat: datetime = field(default_factory=lambda: datetime.now(timezone.utc))
    registered_at: datetime = field(default_factory=lambda: datetime.now(timezone.utc))
    memory_usage: float = 0.0
    gpu_usage: float = 0.0
    active_tasks: list[str] = field(default_factory=list)
    dirty: bool = False

    def to_worker(self) -> Worker:
        return Worker(
            worker_id=self.worker_id,
            resource_profile=self.resource_profile,
            capabilities=self.capabilities,
            max_concurrent_tasks=self.max_concurrent_tasks,
            available_slots=self.available_slots,
            hardware=self.hardware,
            status=self.status,
            last_heartbeat=self.last_heartbeat,
            registered_at=self.registered_at,
            memory_usage=self.memory_usage,
            gpu_usage=self.gpu_usage,
            active_tasks=self.active_tasks,
        )


class WorkerPool:
    def __init__(
        self,
        conn: sqlite3.Connection,
        heartbeat_timeout_s: int = 60,
        sync_interval_s: float = 10.0,
    ):
        self._conn = conn
        self._workers: dict[str, WorkerState] = {}
        self._heartbeat_timeout = timedelta(seconds=heartbeat_timeout_s)
        self._sync_interval_s = sync_interval_s
        self._sync_task: asyncio.Task | None = None
        self._running = False
        self._load_from_db()

    def _load_from_db(self) -> None:
        workers = task_db.list_workers(self._conn)
        for w in workers:
            if w.status == WorkerStatus.OFFLINE:
                continue
            self._workers[w.worker_id] = WorkerState(
                worker_id=w.worker_id,
                resource_profile=w.resource_profile,
                capabilities=w.capabilities,
                max_concurrent_tasks=w.max_concurrent_tasks,
                available_slots=w.available_slots,
                hardware=w.hardware,
                status=w.status,
                last_heartbeat=w.last_heartbeat or datetime.now(timezone.utc),
                registered_at=w.registered_at or datetime.now(timezone.utc),
                memory_usage=w.memory_usage,
                gpu_usage=w.gpu_usage,
                active_tasks=w.active_tasks,
            )
        logger.info("Loaded %d workers from DB", len(self._workers))

    def register(self, reg: WorkerRegistration) -> WorkerState:
        now = datetime.now(timezone.utc)
        state = WorkerState(
            worker_id=reg.worker_id,
            resource_profile=reg.resource_profile,
            capabilities=reg.capabilities,
            max_concurrent_tasks=reg.max_concurrent_tasks,
            available_slots=reg.max_concurrent_tasks,
            hardware=reg.hardware,
            status=WorkerStatus.IDLE,
            last_heartbeat=now,
            registered_at=now,
            dirty=True,
        )
        self._workers[reg.worker_id] = state
        task_db.upsert_worker(self._conn, state.to_worker())
        logger.info("Worker registered: %s (profile=%s, slots=%d)",
                     reg.worker_id, reg.resource_profile, reg.max_concurrent_tasks)
        return state

    def get(self, worker_id: str) -> WorkerState | None:
        return self._workers.get(worker_id)

    def update_heartbeat(
        self,
        worker_id: str,
        available_slots: int,
        active_tasks: list[str],
        memory_usage: float = 0.0,
        gpu_usage: float = 0.0,
    ) -> bool:
        state = self._workers.get(worker_id)
        if state is None:
            return False
        state.available_slots = available_slots
        state.active_tasks = active_tasks
        state.memory_usage = memory_usage
        state.gpu_usage = gpu_usage
        state.last_heartbeat = datetime.now(timezone.utc)
        state.status = WorkerStatus.IDLE if available_slots > 0 else WorkerStatus.BUSY
        state.dirty = True
        return True

    def release_slot(self, worker_id: str, task_id: str) -> None:
        state = self._workers.get(worker_id)
        if state is None:
            return
        if task_id in state.active_tasks:
            state.active_tasks.remove(task_id)
        if state.available_slots < state.max_concurrent_tasks:
            state.available_slots += 1
        state.status = WorkerStatus.IDLE if state.available_slots > 0 else WorkerStatus.BUSY
        state.dirty = True

    def consume_slot(self, worker_id: str, task_id: str) -> None:
        state = self._workers.get(worker_id)
        if state is None:
            return
        if state.available_slots > 0:
            state.available_slots -= 1
        if task_id not in state.active_tasks:
            state.active_tasks.append(task_id)
        state.status = WorkerStatus.IDLE if state.available_slots > 0 else WorkerStatus.BUSY
        state.dirty = True

    def check_stale_workers(self) -> list[str]:
        now = datetime.now(timezone.utc)
        stale_ids: list[str] = []
        for wid, state in list(self._workers.items()):
            if state.status == WorkerStatus.OFFLINE:
                continue
            if now - state.last_heartbeat > self._heartbeat_timeout:
                logger.warning("Worker %s heartbeat timeout, marking offline", wid)
                state.status = WorkerStatus.OFFLINE
                state.available_slots = 0
                state.dirty = True
                stale_ids.append(wid)
                task_db.mark_worker_offline(self._conn, wid)
        return stale_ids

    def list_online(self) -> list[WorkerState]:
        return [
            s for s in self._workers.values()
            if s.status != WorkerStatus.OFFLINE
        ]

    # --- Periodic sync ---

    async def start_sync(self) -> None:
        self._running = True
        self._sync_task = asyncio.create_task(self._periodic_sync())

    async def stop_sync(self) -> None:
        self._running = False
        if self._sync_task:
            self._sync_task.cancel()
            try:
                await self._sync_task
            except asyncio.CancelledError:
                pass
        self._flush_to_db()

    async def _periodic_sync(self) -> None:
        while self._running:
            try:
                await asyncio.sleep(self._sync_interval_s)
                if not self._running:
                    break
                await asyncio.to_thread(self._flush_to_db)
            except asyncio.CancelledError:
                break
            except Exception as e:
                logger.error("Worker pool sync failed: %s", e)

    def _flush_to_db(self) -> None:
        flushed = 0
        for state in self._workers.values():
            if not state.dirty:
                continue
            task_db.update_worker_heartbeat(
                self._conn,
                state.worker_id,
                state.available_slots,
                state.active_tasks,
                state.memory_usage,
                state.gpu_usage,
                status=state.status.value,
            )
            state.dirty = False
            flushed += 1
        if flushed:
            logger.debug("Flushed %d worker states to DB", flushed)
