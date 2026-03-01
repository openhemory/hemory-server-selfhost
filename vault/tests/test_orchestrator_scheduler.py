"""Tests for orchestrator StepScheduler and OrchestratorWorkerPool."""

import sqlite3
from datetime import datetime, timedelta, timezone
from unittest.mock import MagicMock

import pytest

from hemory_vault.orchestrator import db as jobs_db
from hemory_vault.orchestrator.circuit_breaker import CircuitBreakerRegistry
from hemory_vault.orchestrator.db import init_jobs_db
from hemory_vault.orchestrator.engine import OrchestratorEngine
from hemory_vault.orchestrator.models import (
    JobStatus,
    StepStatus,
    WorkerRegistration,
    WorkerStatus,
)
from hemory_vault.orchestrator.scheduler import OrchestratorWorkerPool, StepScheduler


# =============================================
# Fixtures
# =============================================

@pytest.fixture
def db_conn(tmp_path):
    conn = init_jobs_db(tmp_path / ".jobs.db")
    yield conn
    conn.close()


@pytest.fixture
def engine(db_conn):
    return OrchestratorEngine(db_conn)


@pytest.fixture
def pool(db_conn):
    return OrchestratorWorkerPool(db_conn, heartbeat_timeout_s=60)


@pytest.fixture
def breakers():
    return CircuitBreakerRegistry()


@pytest.fixture
def mock_config():
    cfg = MagicMock()
    cfg.step_lease_timeout_s = 1200
    cfg.max_jobs_per_user = 10
    cfg.max_concurrent_jobs_global = 100
    cfg.worker_heartbeat_timeout_s = 60
    return cfg


@pytest.fixture
def scheduler(db_conn, engine, pool, breakers, mock_config):
    return StepScheduler(db_conn, engine, pool, breakers, mock_config)


@pytest.fixture
def registered_worker(pool):
    reg = WorkerRegistration(
        worker_id="w-gpu-01",
        resource_profile="gpu-medium",
        capabilities=["preprocess", "asr_segment"],
        max_concurrent_tasks=2,
    )
    pool.register(reg)
    return reg


# =============================================
# TestLeaseNextStep
# =============================================

class TestLeaseNextStep:
    async def test_lease_assigns_step(self, scheduler, engine, registered_worker):
        engine.create_job_dag("transcription", "user-1", {})
        step = await scheduler.lease_next_step(
            registered_worker.worker_id, ["preprocess"],
        )
        assert step is not None
        assert step.type == "preprocess"
        assert step.status == StepStatus.LEASED
        assert step.worker_id == registered_worker.worker_id

    async def test_lease_no_available_steps(self, scheduler, registered_worker):
        result = await scheduler.lease_next_step(
            registered_worker.worker_id, ["preprocess"],
        )
        assert result is None

    async def test_lease_unregistered_worker_raises(self, scheduler, engine):
        engine.create_job_dag("transcription", "user-1", {})
        with pytest.raises(LookupError):
            await scheduler.lease_next_step("ghost-worker", ["preprocess"])

    async def test_lease_no_slots_returns_none(self, scheduler, engine, pool, registered_worker):
        engine.create_job_dag("transcription", "user-1", {})
        pool.consume_slot(registered_worker.worker_id, "fake-1")
        pool.consume_slot(registered_worker.worker_id, "fake-2")
        result = await scheduler.lease_next_step(
            registered_worker.worker_id, ["preprocess"],
        )
        assert result is None

    async def test_lease_circuit_breaker_blocks(
        self, scheduler, engine, breakers, pool,
    ):
        reg = WorkerRegistration(
            worker_id="w-asr-only",
            resource_profile="gpu-medium",
            capabilities=["asr_segment"],
            max_concurrent_tasks=4,
        )
        pool.register(reg)
        engine.create_job_dag("transcription", "user-1", {})

        breakers.register("azure_asr", max_concurrent=1)
        breakers.acquire("azure_asr")

        result = await scheduler.lease_next_step("w-asr-only", ["asr_segment"])
        assert result is None


# =============================================
# TestCompleteStep
# =============================================

class TestCompleteStep:
    async def test_complete_updates_status(self, scheduler, engine, db_conn, registered_worker):
        engine.create_job_dag("transcription", "user-1", {})
        step = await scheduler.lease_next_step(
            registered_worker.worker_id, ["preprocess"],
        )
        ok = await scheduler.complete_step(step.step_id, registered_worker.worker_id)
        assert ok
        updated = jobs_db.get_step(db_conn, step.step_id)
        assert updated.status == StepStatus.SUCCEEDED
        assert updated.progress == 1.0

    async def test_complete_records_artifacts(self, scheduler, engine, db_conn, registered_worker):
        engine.create_job_dag("transcription", "user-1", {})
        step = await scheduler.lease_next_step(
            registered_worker.worker_id, ["preprocess"],
        )
        artifacts = [
            {"name": "output.wav", "uri": "file:///tmp/output.wav", "size_bytes": 1024},
        ]
        await scheduler.complete_step(step.step_id, registered_worker.worker_id, artifacts)
        arts = jobs_db.get_artifacts_by_step(db_conn, step.step_id)
        assert len(arts) == 1
        assert arts[0].name == "output.wav"
        assert arts[0].uri == "file:///tmp/output.wav"

    async def test_complete_releases_slot(self, scheduler, engine, pool, registered_worker):
        engine.create_job_dag("transcription", "user-1", {})
        step = await scheduler.lease_next_step(
            registered_worker.worker_id, ["preprocess"],
        )
        state = pool.get(registered_worker.worker_id)
        assert state.available_slots == 1
        await scheduler.complete_step(step.step_id, registered_worker.worker_id)
        assert state.available_slots == 2

    async def test_complete_wrong_worker_raises(self, scheduler, engine, pool, registered_worker):
        reg2 = WorkerRegistration(
            worker_id="w-other",
            resource_profile="gpu-medium",
            capabilities=["preprocess"],
            max_concurrent_tasks=2,
        )
        pool.register(reg2)
        engine.create_job_dag("transcription", "user-1", {})
        step = await scheduler.lease_next_step(
            registered_worker.worker_id, ["preprocess"],
        )
        with pytest.raises(PermissionError):
            await scheduler.complete_step(step.step_id, "w-other")


# =============================================
# TestFailStep
# =============================================

class TestFailStep:
    async def test_fail_retryable_requeues(self, scheduler, engine, db_conn, registered_worker):
        engine.create_job_dag("transcription", "user-1", {})
        step = await scheduler.lease_next_step(
            registered_worker.worker_id, ["preprocess"],
        )
        ok = await scheduler.fail_step(
            step.step_id, registered_worker.worker_id, "OOM", retryable=True,
        )
        assert ok
        updated = jobs_db.get_step(db_conn, step.step_id)
        assert updated.status == StepStatus.QUEUED
        assert updated.retry_count == 1

    async def test_fail_permanent(self, scheduler, engine, db_conn, registered_worker):
        engine.create_job_dag("transcription", "user-1", {})
        step = await scheduler.lease_next_step(
            registered_worker.worker_id, ["preprocess"],
        )
        ok = await scheduler.fail_step(
            step.step_id, registered_worker.worker_id, "fatal", retryable=False,
        )
        assert ok
        updated = jobs_db.get_step(db_conn, step.step_id)
        assert updated.status == StepStatus.FAILED

    async def test_fail_wrong_worker_raises(self, scheduler, engine, pool, registered_worker):
        reg2 = WorkerRegistration(
            worker_id="w-other",
            resource_profile="gpu-medium",
            capabilities=["preprocess"],
            max_concurrent_tasks=2,
        )
        pool.register(reg2)
        engine.create_job_dag("transcription", "user-1", {})
        step = await scheduler.lease_next_step(
            registered_worker.worker_id, ["preprocess"],
        )
        with pytest.raises(PermissionError):
            await scheduler.fail_step(step.step_id, "w-other", "err")


# =============================================
# TestCancelJob
# =============================================

class TestCancelJob:
    async def test_cancel_running_job(self, scheduler, engine, db_conn):
        job = engine.create_job_dag("transcription", "user-1", {})
        await scheduler.cancel_job(job.job_id, "user-1")
        updated = jobs_db.get_job(db_conn, job.job_id)
        assert updated.status == JobStatus.CANCELED
        steps = jobs_db.list_steps_by_job(db_conn, job.job_id)
        for s in steps:
            assert s.status == StepStatus.CANCELED

    async def test_cancel_wrong_user_raises(self, scheduler, engine):
        job = engine.create_job_dag("transcription", "user-1", {})
        with pytest.raises(PermissionError):
            await scheduler.cancel_job(job.job_id, "user-2")

    async def test_cancel_completed_job_raises(self, scheduler, engine, db_conn):
        job = engine.create_job_dag("transcription", "user-1", {})
        jobs_db.update_job_status(db_conn, job.job_id, JobStatus.SUCCEEDED)
        with pytest.raises(ValueError):
            await scheduler.cancel_job(job.job_id, "user-1")


# =============================================
# TestOrchestratorWorkerPool
# =============================================

class TestOrchestratorWorkerPool:
    def test_register_and_get(self, pool):
        reg = WorkerRegistration(
            worker_id="w-01",
            resource_profile="gpu-medium",
            capabilities=["preprocess"],
            max_concurrent_tasks=2,
        )
        pool.register(reg)
        state = pool.get("w-01")
        assert state is not None
        assert state.worker_id == "w-01"
        assert state.available_slots == 2
        assert state.status == WorkerStatus.IDLE

    def test_heartbeat_returns_cancel_steps(self, pool):
        reg = WorkerRegistration(
            worker_id="w-hb",
            resource_profile="cpu-only",
            capabilities=["preprocess"],
            max_concurrent_tasks=2,
        )
        pool.register(reg)
        pool.schedule_cancel("w-hb", ["step-x", "step-y"])
        ok, cancel_ids = pool.update_heartbeat("w-hb", 2, [])
        assert ok
        assert set(cancel_ids) == {"step-x", "step-y"}
        # Second heartbeat should have no cancel steps
        ok2, cancel_ids2 = pool.update_heartbeat("w-hb", 2, [])
        assert cancel_ids2 == []

    def test_unregister_returns_active_steps(self, pool):
        reg = WorkerRegistration(
            worker_id="w-unreg",
            resource_profile="gpu-medium",
            capabilities=["preprocess"],
            max_concurrent_tasks=2,
        )
        pool.register(reg)
        pool.consume_slot("w-unreg", "step-a")
        pool.consume_slot("w-unreg", "step-b")
        orphans = pool.unregister("w-unreg")
        assert set(orphans) == {"step-a", "step-b"}
        assert pool.get("w-unreg") is None

    def test_stale_worker_detection(self, pool):
        reg = WorkerRegistration(
            worker_id="w-stale",
            resource_profile="cpu-only",
            capabilities=["preprocess"],
            max_concurrent_tasks=1,
        )
        pool.register(reg)
        state = pool.get("w-stale")
        state.last_heartbeat = datetime.now(timezone.utc) - timedelta(seconds=120)
        stale = pool.check_stale_workers()
        assert "w-stale" in stale
        assert state.status == WorkerStatus.OFFLINE

    def test_slot_consume_and_release(self, pool):
        reg = WorkerRegistration(
            worker_id="w-slot",
            resource_profile="gpu-medium",
            capabilities=["preprocess"],
            max_concurrent_tasks=2,
        )
        pool.register(reg)
        pool.consume_slot("w-slot", "step-1")
        state = pool.get("w-slot")
        assert state.available_slots == 1
        assert "step-1" in state.active_steps

        pool.release_slot("w-slot", "step-1")
        assert state.available_slots == 2
        assert "step-1" not in state.active_steps
