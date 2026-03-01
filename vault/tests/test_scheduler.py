"""Tests for task scheduler core, DB, worker pool, profiles, and API."""

import json
import sqlite3
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest.mock import patch

import pytest
from fastapi.testclient import TestClient

from hemory_vault.scheduler.models import (
    HardwareInfo,
    Task,
    TaskPriority,
    TaskStatus,
    TaskSubmitRequest,
    Worker,
    WorkerHeartbeat,
    WorkerRegistration,
    WorkerStatus,
)
from hemory_vault.scheduler.profiles import (
    PROFILE_RANK,
    TASK_TYPE_REGISTRY,
    profile_gte,
    profile_rank,
)
from hemory_vault.scheduler import db as task_db
from hemory_vault.scheduler.worker_pool import WorkerPool
from hemory_vault.scheduler.scheduler import TaskScheduler


# =============================================
# Fixtures
# =============================================

@pytest.fixture
def db_conn(tmp_path):
    conn = task_db.init_task_db(tmp_path / ".tasks.db")
    yield conn
    conn.close()


@pytest.fixture
def sample_worker_reg():
    return WorkerRegistration(
        worker_id="worker-test-01",
        resource_profile="gpu-medium",
        capabilities=["transcription", "preprocess"],
        max_concurrent_tasks=2,
        hardware=HardwareInfo(gpu_model="Apple M2", cpu_cores=8, ram_mb=16384),
    )


@pytest.fixture
def pool(db_conn):
    return WorkerPool(db_conn, heartbeat_timeout_s=60)


@pytest.fixture
def mock_config(tmp_path):
    with patch("hemory_vault.scheduler.scheduler.VaultConfig") as MockCfg:
        cfg = MockCfg()
        cfg.vault_data_path = tmp_path / "vault_data"
        cfg.vault_data_path.mkdir()
        cfg.task_db_path = tmp_path / ".tasks.db"
        cfg.max_concurrent_tasks_global = 100
        cfg.max_tasks_per_user = 10
        cfg.worker_heartbeat_timeout_s = 60
        cfg.task_assignment_timeout_s = 1200
        cfg.resource_profiles_order = ["cpu-only", "gpu-medium", "gpu-large"]
        yield cfg


@pytest.fixture
def scheduler(db_conn, pool, mock_config):
    return TaskScheduler(db_conn, pool, mock_config)


# =============================================
# 10.5 profiles.py tests
# =============================================

class TestProfiles:
    def test_profile_rank_ordering(self):
        assert profile_rank("cpu-only") < profile_rank("gpu-medium")
        assert profile_rank("gpu-medium") < profile_rank("gpu-large")

    def test_profile_rank_unknown(self):
        assert profile_rank("unknown") == -1

    def test_profile_gte(self):
        assert profile_gte("gpu-large", "gpu-medium")
        assert profile_gte("gpu-medium", "gpu-medium")
        assert profile_gte("gpu-medium", "cpu-only")
        assert not profile_gte("cpu-only", "gpu-medium")

    def test_task_type_registry_completeness(self):
        for name, cfg in TASK_TYPE_REGISTRY.items():
            assert cfg.mode in ("sync", "async")
            if cfg.mode == "async":
                assert cfg.min_profile in PROFILE_RANK
                assert cfg.preferred_profile in PROFILE_RANK

    def test_sync_types_exist(self):
        sync_types = [k for k, v in TASK_TYPE_REGISTRY.items() if v.mode == "sync"]
        assert "metadata_query" in sync_types
        assert "search" in sync_types

    def test_async_types_exist(self):
        async_types = [k for k, v in TASK_TYPE_REGISTRY.items() if v.mode == "async"]
        assert "transcription" in async_types
        assert "voiceprint" in async_types
        assert "preprocess" in async_types


# =============================================
# 10.4 tasks.db CRUD tests
# =============================================

class TestTaskDB:
    def test_insert_and_get(self, db_conn):
        task = Task(
            task_id="t-001", type="transcription", user_id="user-a",
            status=TaskStatus.QUEUED, priority=TaskPriority.NORMAL,
            params={"base_name": "20260226_140000"},
            created_at=datetime.now(timezone.utc),
        )
        task_db.insert_task(db_conn, task)
        got = task_db.get_task(db_conn, "t-001")
        assert got is not None
        assert got.task_id == "t-001"
        assert got.type == "transcription"
        assert got.status == TaskStatus.QUEUED

    def test_get_nonexistent(self, db_conn):
        assert task_db.get_task(db_conn, "nope") is None

    def test_update_status(self, db_conn):
        task = Task(
            task_id="t-002", type="preprocess", user_id="user-a",
            status=TaskStatus.QUEUED, created_at=datetime.now(timezone.utc),
        )
        task_db.insert_task(db_conn, task)
        ok = task_db.update_task_status(
            db_conn, "t-002", TaskStatus.ASSIGNED, worker_id="w-01",
        )
        assert ok
        got = task_db.get_task(db_conn, "t-002")
        assert got.status == TaskStatus.ASSIGNED
        assert got.worker_id == "w-01"
        assert got.assigned_at is not None

    def test_list_by_user(self, db_conn):
        for i in range(5):
            task_db.insert_task(db_conn, Task(
                task_id=f"t-{i}", type="transcription", user_id="user-b",
                status=TaskStatus.QUEUED, created_at=datetime.now(timezone.utc),
            ))
        task_db.insert_task(db_conn, Task(
            task_id="t-other", type="transcription", user_id="user-c",
            status=TaskStatus.QUEUED, created_at=datetime.now(timezone.utc),
        ))
        tasks, total = task_db.list_tasks_by_user(db_conn, "user-b")
        assert total == 5
        assert all(t.user_id == "user-b" for t in tasks)

    def test_list_by_status(self, db_conn):
        task_db.insert_task(db_conn, Task(
            task_id="t-q", type="transcription", user_id="u",
            status=TaskStatus.QUEUED, created_at=datetime.now(timezone.utc),
        ))
        task_db.insert_task(db_conn, Task(
            task_id="t-c", type="transcription", user_id="u",
            status=TaskStatus.COMPLETED, created_at=datetime.now(timezone.utc),
        ))
        queued = task_db.list_tasks_by_status(db_conn, "queued")
        assert len(queued) == 1
        assert queued[0].task_id == "t-q"

    def test_count_active_tasks(self, db_conn):
        for i, st in enumerate([TaskStatus.QUEUED, TaskStatus.ASSIGNED, TaskStatus.PROCESSING, TaskStatus.COMPLETED]):
            task_db.insert_task(db_conn, Task(
                task_id=f"t-a{i}", type="transcription", user_id="user-x",
                status=st, created_at=datetime.now(timezone.utc),
            ))
        assert task_db.count_active_tasks_for_user(db_conn, "user-x") == 3

    def test_atomic_assign(self, db_conn):
        task_db.insert_task(db_conn, Task(
            task_id="t-assign", type="transcription", user_id="u",
            status=TaskStatus.QUEUED, priority=TaskPriority.NORMAL,
            resource_requirement={"min_profile_rank": 1},
            created_at=datetime.now(timezone.utc),
        ))
        # Worker with sufficient profile
        result = task_db.assign_next_task(db_conn, "w-01", ["transcription"], 2)
        assert result is not None
        assert result.task_id == "t-assign"
        assert result.status == TaskStatus.ASSIGNED
        assert result.worker_id == "w-01"

        # No more tasks
        result2 = task_db.assign_next_task(db_conn, "w-01", ["transcription"], 2)
        assert result2 is None

    def test_atomic_assign_profile_mismatch(self, db_conn):
        task_db.insert_task(db_conn, Task(
            task_id="t-gpu", type="voiceprint", user_id="u",
            status=TaskStatus.QUEUED,
            resource_requirement={"min_profile_rank": 1},
            created_at=datetime.now(timezone.utc),
        ))
        # cpu-only worker (rank 0) cannot take gpu-medium task (rank 1)
        result = task_db.assign_next_task(db_conn, "w-cpu", ["voiceprint"], 0)
        assert result is None

    def test_priority_ordering(self, db_conn):
        task_db.insert_task(db_conn, Task(
            task_id="t-low", type="preprocess", user_id="u",
            status=TaskStatus.QUEUED, priority=TaskPriority.LOW,
            created_at=datetime.now(timezone.utc),
        ))
        task_db.insert_task(db_conn, Task(
            task_id="t-urgent", type="preprocess", user_id="u",
            status=TaskStatus.QUEUED, priority=TaskPriority.URGENT,
            created_at=datetime.now(timezone.utc),
        ))
        result = task_db.assign_next_task(db_conn, "w-01", ["preprocess"], 0)
        assert result.task_id == "t-urgent"


# =============================================
# 10.3 WorkerPool tests
# =============================================

class TestWorkerPool:
    def test_register(self, pool, sample_worker_reg):
        state = pool.register(sample_worker_reg)
        assert state.worker_id == "worker-test-01"
        assert state.available_slots == 2
        assert state.status == WorkerStatus.IDLE

    def test_register_duplicate_overwrites(self, pool, sample_worker_reg):
        pool.register(sample_worker_reg)
        sample_worker_reg.max_concurrent_tasks = 4
        state = pool.register(sample_worker_reg)
        assert state.max_concurrent_tasks == 4
        assert state.available_slots == 4

    def test_heartbeat_update(self, pool, sample_worker_reg):
        pool.register(sample_worker_reg)
        ok = pool.update_heartbeat("worker-test-01", 1, ["task-1"], 0.5, 0.8)
        assert ok
        state = pool.get("worker-test-01")
        assert state.available_slots == 1
        assert state.memory_usage == 0.5
        assert state.gpu_usage == 0.8

    def test_heartbeat_unregistered(self, pool):
        assert not pool.update_heartbeat("ghost", 1, [], 0, 0)

    def test_stale_detection(self, pool, sample_worker_reg):
        pool.register(sample_worker_reg)
        state = pool.get("worker-test-01")
        state.last_heartbeat = datetime.now(timezone.utc) - timedelta(seconds=120)
        stale = pool.check_stale_workers()
        assert "worker-test-01" in stale
        assert state.status == WorkerStatus.OFFLINE

    def test_slot_management(self, pool, sample_worker_reg):
        pool.register(sample_worker_reg)
        pool.consume_slot("worker-test-01", "task-a")
        state = pool.get("worker-test-01")
        assert state.available_slots == 1
        assert "task-a" in state.active_tasks

        pool.release_slot("worker-test-01", "task-a")
        state = pool.get("worker-test-01")
        assert state.available_slots == 2
        assert "task-a" not in state.active_tasks


# =============================================
# 10.1 & 10.2 TaskScheduler tests
# =============================================

class TestTaskScheduler:
    @pytest.mark.asyncio
    async def test_submit_sync(self, scheduler):
        req = TaskSubmitRequest(type="metadata_query", params={"q": "test"})
        task = await scheduler.submit_task(req, "user-1")
        assert task.status == TaskStatus.COMPLETED
        assert task.result is not None

    @pytest.mark.asyncio
    async def test_submit_async(self, scheduler):
        req = TaskSubmitRequest(type="transcription", params={"base_name": "20260226_140000"})
        task = await scheduler.submit_task(req, "user-1")
        assert task.status == TaskStatus.QUEUED
        assert task.task_id is not None

    @pytest.mark.asyncio
    async def test_submit_unknown_type(self, scheduler):
        req = TaskSubmitRequest(type="nonexistent")
        with pytest.raises(ValueError, match="Unknown task type"):
            await scheduler.submit_task(req, "user-1")

    @pytest.mark.asyncio
    async def test_submit_user_limit(self, scheduler, mock_config):
        mock_config.max_tasks_per_user = 2
        for i in range(2):
            await scheduler.submit_task(
                TaskSubmitRequest(type="transcription"), f"user-limit",
            )
        with pytest.raises(PermissionError):
            await scheduler.submit_task(
                TaskSubmitRequest(type="transcription"), "user-limit",
            )

    @pytest.mark.asyncio
    async def test_assign_next(self, scheduler, pool, sample_worker_reg):
        pool.register(sample_worker_reg)
        await scheduler.submit_task(
            TaskSubmitRequest(type="transcription"), "user-1",
        )
        task = await scheduler.assign_next("worker-test-01", ["transcription"])
        assert task is not None
        assert task.status == TaskStatus.ASSIGNED
        state = pool.get("worker-test-01")
        assert state.available_slots == 1

    @pytest.mark.asyncio
    async def test_assign_no_worker(self, scheduler):
        with pytest.raises(LookupError):
            await scheduler.assign_next("ghost", ["transcription"])

    @pytest.mark.asyncio
    async def test_assign_no_tasks(self, scheduler, pool, sample_worker_reg):
        pool.register(sample_worker_reg)
        task = await scheduler.assign_next("worker-test-01", ["transcription"])
        assert task is None

    @pytest.mark.asyncio
    async def test_assign_cpu_fallback(self, scheduler, pool):
        cpu_reg = WorkerRegistration(
            worker_id="w-cpu", resource_profile="cpu-only",
            capabilities=["transcription", "preprocess"],
            max_concurrent_tasks=4,
        )
        pool.register(cpu_reg)
        # transcription min_profile=gpu-medium, but fallback_to_cpu=True
        # The task's resource_requirement.min_profile_rank is set by scheduler
        await scheduler.submit_task(
            TaskSubmitRequest(type="preprocess"), "user-1",
        )
        task = await scheduler.assign_next("w-cpu", ["preprocess"])
        assert task is not None

    @pytest.mark.asyncio
    async def test_complete_task(self, scheduler, pool, sample_worker_reg):
        pool.register(sample_worker_reg)
        submitted = await scheduler.submit_task(
            TaskSubmitRequest(type="transcription"), "user-1",
        )
        assigned = await scheduler.assign_next("worker-test-01", ["transcription"])
        ok = await scheduler.complete_task(assigned.task_id, "worker-test-01", {"srt": "..."})
        assert ok
        task = await scheduler.get_task(assigned.task_id)
        assert task.status == TaskStatus.COMPLETED
        assert pool.get("worker-test-01").available_slots == 2

    @pytest.mark.asyncio
    async def test_fail_retryable(self, scheduler, pool, sample_worker_reg):
        pool.register(sample_worker_reg)
        await scheduler.submit_task(TaskSubmitRequest(type="transcription"), "user-1")
        assigned = await scheduler.assign_next("worker-test-01", ["transcription"])
        ok = await scheduler.fail_task(assigned.task_id, "worker-test-01", "OOM", retryable=True)
        assert ok
        task = await scheduler.get_task(assigned.task_id)
        assert task.status == TaskStatus.QUEUED
        assert task.retry_count == 1

    @pytest.mark.asyncio
    async def test_fail_non_retryable(self, scheduler, pool, sample_worker_reg):
        pool.register(sample_worker_reg)
        await scheduler.submit_task(TaskSubmitRequest(type="transcription"), "user-1")
        assigned = await scheduler.assign_next("worker-test-01", ["transcription"])
        ok = await scheduler.fail_task(assigned.task_id, "worker-test-01", "fatal", retryable=False)
        assert ok
        task = await scheduler.get_task(assigned.task_id)
        assert task.status == TaskStatus.FAILED

    @pytest.mark.asyncio
    async def test_cancel_queued(self, scheduler):
        submitted = await scheduler.submit_task(
            TaskSubmitRequest(type="transcription"), "user-1",
        )
        ok = await scheduler.cancel_task(submitted.task_id, "user-1")
        assert ok
        task = await scheduler.get_task(submitted.task_id)
        assert task.status == TaskStatus.CANCELLED

    @pytest.mark.asyncio
    async def test_cancel_completed_fails(self, scheduler, pool, sample_worker_reg):
        pool.register(sample_worker_reg)
        submitted = await scheduler.submit_task(
            TaskSubmitRequest(type="transcription"), "user-1",
        )
        assigned = await scheduler.assign_next("worker-test-01", ["transcription"])
        await scheduler.complete_task(assigned.task_id, "worker-test-01", {})
        with pytest.raises(ValueError, match="terminal state"):
            await scheduler.cancel_task(assigned.task_id, "user-1")

    @pytest.mark.asyncio
    async def test_cancel_wrong_user(self, scheduler):
        submitted = await scheduler.submit_task(
            TaskSubmitRequest(type="transcription"), "user-1",
        )
        with pytest.raises(PermissionError):
            await scheduler.cancel_task(submitted.task_id, "user-2")
