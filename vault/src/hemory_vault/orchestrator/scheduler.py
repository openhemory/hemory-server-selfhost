"""Step scheduler — lease, complete, fail, cancel, cleanup."""

from __future__ import annotations

import asyncio
import logging
import sqlite3
import uuid
from datetime import datetime, timedelta, timezone

from hemory_vault.config import VaultConfig
from hemory_vault.orchestrator import db as jobs_db
from hemory_vault.orchestrator.circuit_breaker import CircuitBreakerRegistry
from hemory_vault.orchestrator.engine import OrchestratorEngine
from hemory_vault.orchestrator.models import (
    Artifact,
    Attempt,
    AttemptStatus,
    Job,
    JobStatus,
    JobStep,
    StepStatus,
)
from hemory_vault.orchestrator.profiles import STEP_TYPE_REGISTRY, profile_rank

logger = logging.getLogger(__name__)


class StepScheduler:
    def __init__(
        self,
        conn: sqlite3.Connection,
        engine: OrchestratorEngine,
        pool: "OrchestratorWorkerPool",
        breakers: CircuitBreakerRegistry,
        config: VaultConfig,
    ):
        self._conn = conn
        self._engine = engine
        self._pool = pool
        self._breakers = breakers
        self._config = config
        self._cleanup_task: asyncio.Task | None = None
        self._running = False

    # --- Lease ---

    async def lease_next_step(
        self, worker_id: str, capabilities: list[str],
    ) -> JobStep | None:
        worker = self._pool.get(worker_id)
        if worker is None:
            raise LookupError(f"Worker {worker_id} not registered")
        if worker.available_slots <= 0:
            return None

        worker_rank = profile_rank(worker.resource_profile)

        # Filter capabilities by circuit breaker availability (atomic acquire)
        # Also exclude vault-execution steps — they run in-process, not via Worker
        allowed_caps = []
        acquired_providers: list[str] = []
        for cap in capabilities:
            step_cfg = STEP_TYPE_REGISTRY.get(cap)
            if step_cfg and step_cfg.execution == "vault":
                continue  # Vault-side steps are not leasable by Workers
            if step_cfg and step_cfg.provider:
                if not self._breakers.acquire(step_cfg.provider):
                    continue
                acquired_providers.append(step_cfg.provider)
            allowed_caps.append(cap)

        if not allowed_caps:
            return None

        step = await asyncio.to_thread(
            jobs_db.lease_next_step, self._conn, worker_id, allowed_caps, worker_rank,
        )
        if step is None:
            # Release all pre-acquired breaker slots since no step was leased
            for prov in acquired_providers:
                self._breakers.release_unused(prov)
            return None

        # Release breaker slots for providers NOT matching the leased step
        leased_cfg = STEP_TYPE_REGISTRY.get(step.type)
        leased_provider = leased_cfg.provider if leased_cfg else None
        for prov in acquired_providers:
            if prov != leased_provider:
                self._breakers.release_unused(prov)

        # Record attempt
        attempt = Attempt(
            attempt_id=str(uuid.uuid4()),
            step_id=step.step_id,
            worker_id=worker_id,
            status=AttemptStatus.RUNNING,
            started_at=datetime.now(timezone.utc),
        )
        await asyncio.to_thread(jobs_db.insert_attempt, self._conn, attempt)

        self._pool.consume_slot(worker_id, step.step_id)
        logger.info("Step %s leased to worker %s", step.step_id, worker_id)
        return step

    # --- Complete ---

    async def complete_step(
        self,
        step_id: str,
        worker_id: str,
        output_artifacts: list[dict] | None = None,
    ) -> bool:
        # Validate artifact payload before any state mutation
        if output_artifacts:
            for i, art_data in enumerate(output_artifacts):
                if not isinstance(art_data, dict) or "uri" not in art_data:
                    raise ValueError(
                        f"Artifact [{i}] missing required 'uri' field"
                    )

        step = await asyncio.to_thread(jobs_db.get_step, self._conn, step_id)
        if step is None:
            return False
        if step.worker_id != worker_id:
            raise PermissionError(f"Worker {worker_id} does not own step {step_id}")

        # Atomic transaction: status + artifacts + attempt in one commit
        artifacts = []
        if output_artifacts:
            for art_data in output_artifacts:
                artifacts.append(Artifact(
                    artifact_id=str(uuid.uuid4()),
                    step_id=step_id,
                    job_id=step.job_id,
                    name=art_data.get("name", "output"),
                    uri=art_data["uri"],
                    content_hash=art_data.get("content_hash"),
                    size_bytes=art_data.get("size_bytes"),
                    created_at=datetime.now(timezone.utc),
                ))

        ok = await asyncio.to_thread(
            jobs_db.complete_step_atomic, self._conn, step_id, step.job_id,
            worker_id, artifacts,
        )
        if not ok:
            return False

        # Release circuit breaker (in-memory, safe outside txn)
        step_cfg = STEP_TYPE_REGISTRY.get(step.type)
        if step_cfg and step_cfg.provider:
            self._breakers.release_success(step_cfg.provider)

        # Release worker slot
        self._pool.release_slot(worker_id, step_id)

        # Trigger engine
        self._engine.on_step_complete(step_id)

        logger.info("Step %s completed by worker %s", step_id, worker_id)
        return True

    # --- Fail ---

    async def fail_step(
        self,
        step_id: str,
        worker_id: str,
        error: str,
        retryable: bool = True,
    ) -> bool:
        step = await asyncio.to_thread(jobs_db.get_step, self._conn, step_id)
        if step is None:
            return False
        if step.worker_id != worker_id:
            raise PermissionError(f"Worker {worker_id} does not own step {step_id}")

        # Release circuit breaker
        step_cfg = STEP_TYPE_REGISTRY.get(step.type)
        if step_cfg and step_cfg.provider:
            self._breakers.release_failure(step_cfg.provider)

        # Release worker slot
        self._pool.release_slot(worker_id, step_id)

        # Update attempt
        await self._complete_attempt(step_id, worker_id, AttemptStatus.FAILED, error=error)

        if retryable and step.retry_count < step.max_retries:
            ok = await asyncio.to_thread(
                jobs_db.update_step_status, self._conn, step_id, StepStatus.QUEUED,
                worker_id="", increment_retry=True,
            )
            logger.warning(
                "Step %s failed (retry %d/%d): %s",
                step_id, step.retry_count + 1, step.max_retries, error,
            )
        else:
            ok = await asyncio.to_thread(
                jobs_db.update_step_status, self._conn, step_id, StepStatus.FAILED,
            )
            logger.error("Step %s failed permanently: %s", step_id, error)
            self._engine.on_step_fail(step_id)

        return ok

    # --- Cancel ---

    async def cancel_job(self, job_id: str, user_id: str) -> bool:
        job = await asyncio.to_thread(jobs_db.get_job, self._conn, job_id)
        if job is None:
            raise LookupError(f"Job {job_id} not found")
        if job.user_id != user_id:
            raise PermissionError("Cannot cancel another user's job")
        if job.status in (JobStatus.SUCCEEDED, JobStatus.FAILED, JobStatus.CANCELED):
            raise ValueError(f"Job already in terminal state: {job.status.value}")

        # Cancel all non-terminal steps
        steps = await asyncio.to_thread(jobs_db.list_steps_by_job, self._conn, job_id)
        for step in steps:
            if step.status in (StepStatus.SUCCEEDED, StepStatus.FAILED, StepStatus.CANCELED):
                continue
            was_active = step.status in (StepStatus.LEASED, StepStatus.RUNNING)
            await asyncio.to_thread(
                jobs_db.update_step_status, self._conn, step.step_id, StepStatus.CANCELED,
            )
            if was_active:
                self._release_breaker_for_step(step)
            if step.worker_id:
                self._pool.release_slot(step.worker_id, step.step_id)

        ok = await asyncio.to_thread(
            jobs_db.update_job_status, self._conn, job_id, JobStatus.CANCELED,
        )
        logger.info("Job %s canceled", job_id)
        return ok

    # --- Progress ---

    async def update_step_progress(
        self, step_id: str, worker_id: str, progress: float, message: str | None = None,
    ) -> bool:
        step = await asyncio.to_thread(jobs_db.get_step, self._conn, step_id)
        if step is None:
            return False
        if step.worker_id != worker_id:
            raise PermissionError(f"Worker {worker_id} does not own step {step_id}")

        ok = await asyncio.to_thread(
            jobs_db.update_step_status, self._conn, step_id, StepStatus.RUNNING,
            progress=progress,
        )

        # Update job-level progress
        if ok:
            job_progress = self._engine.compute_job_progress(step.job_id)
            await asyncio.to_thread(
                jobs_db.update_job_status, self._conn, step.job_id,
                JobStatus.RUNNING, progress=job_progress,
            )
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
                await self._cleanup_stale()
            except asyncio.CancelledError:
                break
            except Exception as e:
                logger.error("Cleanup loop error: %s", e)

    def _release_breaker_for_step(self, step: JobStep, *, failed: bool = False) -> None:
        """Release circuit breaker slot for a step being reclaimed."""
        step_cfg = STEP_TYPE_REGISTRY.get(step.type)
        if step_cfg and step_cfg.provider:
            if failed:
                self._breakers.release_failure(step_cfg.provider)
            else:
                self._breakers.release_unused(step_cfg.provider)

    async def _cleanup_stale(self) -> None:
        # 1. Lease timeout: reset leased steps that exceeded timeout
        timeout = timedelta(seconds=self._config.step_lease_timeout_s)
        cutoff = (datetime.now(timezone.utc) - timeout).isoformat()

        leased = await asyncio.to_thread(
            jobs_db.list_steps_by_status, self._conn, StepStatus.LEASED.value,
        )
        running = await asyncio.to_thread(
            jobs_db.list_steps_by_status, self._conn, StepStatus.RUNNING.value,
        )

        for step in [*leased, *running]:
            lease_time = step.leased_at.isoformat() if step.leased_at else ""
            if lease_time and lease_time < cutoff:
                if step.retry_count < step.max_retries:
                    await asyncio.to_thread(
                        jobs_db.update_step_status, self._conn, step.step_id,
                        StepStatus.QUEUED, worker_id="", increment_retry=True,
                    )
                    self._release_breaker_for_step(step)
                    logger.warning("Step %s lease timeout, re-queued", step.step_id)
                else:
                    await asyncio.to_thread(
                        jobs_db.update_step_status, self._conn, step.step_id,
                        StepStatus.FAILED,
                    )
                    self._release_breaker_for_step(step, failed=True)
                    logger.error("Step %s lease timeout, max retries exceeded", step.step_id)
                    self._engine.on_step_fail(step.step_id)

                if step.worker_id:
                    self._pool.release_slot(step.worker_id, step.step_id)

        # 2. Stale workers
        stale_ids = self._pool.check_stale_workers()
        for wid in stale_ids:
            await self._requeue_worker_steps(wid)

        # 3. Retry queued vault-side steps (breaker may have recovered)
        await self._retry_queued_vault_steps()

    async def _requeue_worker_steps(self, worker_id: str) -> None:
        leased = await asyncio.to_thread(
            jobs_db.list_steps_by_status, self._conn, StepStatus.LEASED.value,
        )
        running = await asyncio.to_thread(
            jobs_db.list_steps_by_status, self._conn, StepStatus.RUNNING.value,
        )
        for step in [*leased, *running]:
            if step.worker_id != worker_id:
                continue
            if step.retry_count < step.max_retries:
                await asyncio.to_thread(
                    jobs_db.update_step_status, self._conn, step.step_id,
                    StepStatus.QUEUED, worker_id="", increment_retry=True,
                )
                self._release_breaker_for_step(step)
                logger.warning("Step %s re-queued (worker %s offline)", step.step_id, worker_id)
            else:
                await asyncio.to_thread(
                    jobs_db.update_step_status, self._conn, step.step_id,
                    StepStatus.FAILED,
                )
                self._release_breaker_for_step(step, failed=True)
                self._engine.on_step_fail(step.step_id)

    async def _retry_queued_vault_steps(self) -> None:
        """Periodically sweep QUEUED vault-side steps whose DAG deps are met.

        Covers the case where a vault step failed, was set back to QUEUED,
        but the circuit breaker was OPEN at that moment — without this sweep
        the step would sit in QUEUED forever since Workers skip vault steps.
        Only steps with all depends_on in SUCCEEDED are dispatched, so DAG
        ordering is never violated.
        """
        vault_executor = getattr(self._engine, "_vault_executor", None)
        if vault_executor is None:
            return

        queued = await asyncio.to_thread(
            jobs_db.list_steps_by_status, self._conn, StepStatus.QUEUED.value,
        )
        # Cache job status to avoid repeated lookups
        job_status_cache: dict[str, JobStatus] = {}
        for step in queued:
            step_cfg = STEP_TYPE_REGISTRY.get(step.type)
            if not step_cfg or step_cfg.execution != "vault":
                continue
            if step.step_id in vault_executor._running_tasks:
                continue
            # Skip steps belonging to terminal jobs
            if step.job_id not in job_status_cache:
                job = await asyncio.to_thread(jobs_db.get_job, self._conn, step.job_id)
                job_status_cache[step.job_id] = job.status if job else JobStatus.FAILED
            if job_status_cache[step.job_id] in (
                JobStatus.SUCCEEDED, JobStatus.FAILED, JobStatus.CANCELED,
            ):
                continue
            # Respect DAG: skip steps whose dependencies haven't all succeeded
            if step.depends_on:
                siblings = await asyncio.to_thread(
                    jobs_db.list_steps_by_job, self._conn, step.job_id,
                )
                succeeded = {s.step_id for s in siblings if s.status == StepStatus.SUCCEEDED}
                if not all(d in succeeded for d in step.depends_on):
                    continue
            await vault_executor.try_execute(step.step_id)

    # --- Query helpers ---

    async def get_job(self, job_id: str) -> Job | None:
        return await asyncio.to_thread(jobs_db.get_job, self._conn, job_id)

    async def list_jobs(
        self, user_id: str, *, status: str | None = None, limit: int = 20, offset: int = 0,
    ) -> tuple[list[Job], int]:
        return await asyncio.to_thread(
            jobs_db.list_jobs_by_user, self._conn, user_id,
            status=status, limit=limit, offset=offset,
        )

    async def get_steps(self, job_id: str) -> list[JobStep]:
        return await asyncio.to_thread(jobs_db.list_steps_by_job, self._conn, job_id)

    async def get_artifacts(self, step_id: str) -> list[Artifact]:
        return await asyncio.to_thread(jobs_db.get_artifacts_by_step, self._conn, step_id)

    # --- Internal ---

    async def _complete_attempt(
        self, step_id: str, worker_id: str, status: AttemptStatus, *, error: str | None = None,
    ) -> None:
        attempts = await asyncio.to_thread(jobs_db.list_attempts_by_step, self._conn, step_id)
        for a in reversed(attempts):
            if a.worker_id == worker_id and a.status == AttemptStatus.RUNNING:
                await asyncio.to_thread(
                    jobs_db.update_attempt, self._conn, a.attempt_id, status, error=error,
                )
                break


class OrchestratorWorkerPool:
    """In-memory worker pool for the orchestrator (step-level tracking)."""

    def __init__(
        self,
        conn: sqlite3.Connection,
        heartbeat_timeout_s: int = 60,
    ):
        self._conn = conn
        self._heartbeat_timeout = timedelta(seconds=heartbeat_timeout_s)
        self._workers: dict[str, _WorkerState] = {}
        self._cancel_steps: dict[str, list[str]] = {}  # worker_id → step_ids to cancel
        self._load_from_db()

    def _load_from_db(self) -> None:
        workers = jobs_db.list_workers(self._conn)
        for w in workers:
            if w.status == WorkerStatus.OFFLINE:
                continue
            self._workers[w.worker_id] = _WorkerState(
                worker_id=w.worker_id,
                resource_profile=w.resource_profile,
                capabilities=w.capabilities,
                max_concurrent_tasks=w.max_concurrent_tasks,
                available_slots=w.available_slots,
                status=w.status,
                last_heartbeat=w.last_heartbeat or datetime.now(timezone.utc),
                active_steps=list(w.active_steps),
            )

    def register(self, reg: "WorkerRegistration") -> None:
        from hemory_vault.orchestrator.models import Worker, WorkerStatus as WS
        now = datetime.now(timezone.utc)
        worker = Worker(
            worker_id=reg.worker_id,
            resource_profile=reg.resource_profile,
            capabilities=reg.capabilities,
            max_concurrent_tasks=reg.max_concurrent_tasks,
            available_slots=reg.max_concurrent_tasks,
            hardware=reg.hardware,
            status=WS.IDLE,
            last_heartbeat=now,
            registered_at=now,
        )
        jobs_db.upsert_worker(self._conn, worker)
        self._workers[reg.worker_id] = _WorkerState(
            worker_id=reg.worker_id,
            resource_profile=reg.resource_profile,
            capabilities=reg.capabilities,
            max_concurrent_tasks=reg.max_concurrent_tasks,
            available_slots=reg.max_concurrent_tasks,
            status=WorkerStatus.IDLE,
            last_heartbeat=now,
            active_steps=[],
        )
        logger.info("Worker registered: %s (profile=%s)", reg.worker_id, reg.resource_profile)

    def get(self, worker_id: str) -> "_WorkerState | None":
        return self._workers.get(worker_id)

    def update_heartbeat(
        self,
        worker_id: str,
        available_slots: int,
        active_steps: list[str],
        memory_usage: float = 0.0,
        gpu_usage: float = 0.0,
    ) -> tuple[bool, list[str]]:
        """Update heartbeat. Returns (ok, cancel_step_ids)."""
        state = self._workers.get(worker_id)
        if state is None:
            return False, []
        state.available_slots = available_slots
        state.active_steps = active_steps
        state.last_heartbeat = datetime.now(timezone.utc)
        state.status = WorkerStatus.IDLE if available_slots > 0 else WorkerStatus.BUSY

        jobs_db.update_worker_heartbeat(
            self._conn, worker_id, available_slots, active_steps,
            memory_usage, gpu_usage,
        )

        cancel_ids = self._cancel_steps.pop(worker_id, [])
        return True, cancel_ids

    def consume_slot(self, worker_id: str, step_id: str) -> None:
        state = self._workers.get(worker_id)
        if state is None:
            return
        if state.available_slots > 0:
            state.available_slots -= 1
        if step_id not in state.active_steps:
            state.active_steps.append(step_id)
        state.status = WorkerStatus.IDLE if state.available_slots > 0 else WorkerStatus.BUSY

    def release_slot(self, worker_id: str, step_id: str) -> None:
        state = self._workers.get(worker_id)
        if state is None:
            return
        if step_id in state.active_steps:
            state.active_steps.remove(step_id)
        if state.available_slots < state.max_concurrent_tasks:
            state.available_slots += 1
        state.status = WorkerStatus.IDLE if state.available_slots > 0 else WorkerStatus.BUSY

    def schedule_cancel(self, worker_id: str, step_ids: list[str]) -> None:
        """Schedule step cancellation to be delivered on next heartbeat."""
        existing = self._cancel_steps.get(worker_id, [])
        existing.extend(step_ids)
        self._cancel_steps[worker_id] = existing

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
                stale_ids.append(wid)
                jobs_db.mark_worker_offline(self._conn, wid)
        return stale_ids

    def unregister(self, worker_id: str) -> list[str]:
        """Remove worker. Returns list of active step_ids for reassignment."""
        state = self._workers.pop(worker_id, None)
        jobs_db.delete_worker(self._conn, worker_id)
        if state:
            return list(state.active_steps)
        return []

    def list_online(self) -> list["_WorkerState"]:
        return [s for s in self._workers.values() if s.status != WorkerStatus.OFFLINE]


# Import here to avoid circular imports
from hemory_vault.orchestrator.models import WorkerStatus


class _WorkerState:
    __slots__ = (
        "worker_id", "resource_profile", "capabilities",
        "max_concurrent_tasks", "available_slots", "status",
        "last_heartbeat", "active_steps",
    )

    def __init__(
        self,
        worker_id: str,
        resource_profile: str,
        capabilities: list[str],
        max_concurrent_tasks: int,
        available_slots: int,
        status: WorkerStatus,
        last_heartbeat: datetime,
        active_steps: list[str],
    ):
        self.worker_id = worker_id
        self.resource_profile = resource_profile
        self.capabilities = capabilities
        self.max_concurrent_tasks = max_concurrent_tasks
        self.available_slots = available_slots
        self.status = status
        self.last_heartbeat = last_heartbeat
        self.active_steps = active_steps
