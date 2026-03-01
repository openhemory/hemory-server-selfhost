"""Tests for orchestrator jobs.db CRUD and profiles."""

from datetime import datetime, timezone

import pytest

from hemory_vault.orchestrator.models import (
    Artifact,
    Attempt,
    AttemptStatus,
    HardwareInfo,
    Job,
    JobStatus,
    JobStep,
    StepStatus,
    Worker,
    WorkerStatus,
)
from hemory_vault.orchestrator import db as jobs_db
from hemory_vault.orchestrator.profiles import (
    PROFILE_RANK,
    STEP_TYPE_REGISTRY,
    profile_gte,
    profile_rank,
)


# =============================================
# Fixtures
# =============================================

@pytest.fixture
def db_conn(tmp_path):
    conn = jobs_db.init_jobs_db(tmp_path / "jobs.db")
    yield conn
    conn.close()


@pytest.fixture
def sample_job():
    return Job(
        job_id="job-001",
        type="transcription",
        user_id="user-a",
        status=JobStatus.PENDING,
        priority=50,
        params={"base_name": "20260226_140000"},
        created_at=datetime.now(timezone.utc),
    )


@pytest.fixture
def sample_step():
    return JobStep(
        step_id="step-001",
        job_id="job-001",
        type="preprocess",
        name="preprocess-0",
        status=StepStatus.QUEUED,
        params={"input": "audio.m4a"},
        created_at=datetime.now(timezone.utc),
    )


# =============================================
# Profiles tests
# =============================================

class TestProfiles:
    def test_profile_rank_ordering(self):
        assert profile_rank("cpu-only") < profile_rank("gpu-medium")
        assert profile_rank("gpu-medium") < profile_rank("gpu-large")
        assert profile_rank("unknown") == -1

    def test_profile_gte(self):
        assert profile_gte("gpu-large", "gpu-medium")
        assert profile_gte("gpu-medium", "gpu-medium")
        assert profile_gte("gpu-medium", "cpu-only")
        assert not profile_gte("cpu-only", "gpu-medium")

    def test_step_type_registry_completeness(self):
        for name, cfg in STEP_TYPE_REGISTRY.items():
            assert cfg.min_profile in PROFILE_RANK, f"{name}.min_profile not in PROFILE_RANK"
            assert cfg.preferred_profile in PROFILE_RANK, f"{name}.preferred_profile not in PROFILE_RANK"


# =============================================
# Jobs CRUD tests
# =============================================

class TestJobsCRUD:
    def test_insert_and_get(self, db_conn, sample_job):
        jobs_db.insert_job(db_conn, sample_job)
        got = jobs_db.get_job(db_conn, "job-001")
        assert got is not None
        assert got.job_id == "job-001"
        assert got.type == "transcription"
        assert got.user_id == "user-a"
        assert got.status == JobStatus.PENDING

    def test_get_nonexistent(self, db_conn):
        assert jobs_db.get_job(db_conn, "nope") is None

    def test_update_status(self, db_conn, sample_job):
        jobs_db.insert_job(db_conn, sample_job)
        ok = jobs_db.update_job_status(
            db_conn, "job-001", JobStatus.RUNNING,
            progress=0.5, result_uri="s3://bucket/result", error="partial",
        )
        assert ok
        got = jobs_db.get_job(db_conn, "job-001")
        assert got.status == JobStatus.RUNNING
        assert got.progress == 0.5
        assert got.result_uri == "s3://bucket/result"
        assert got.error == "partial"

    def test_update_running_sets_started_at(self, db_conn, sample_job):
        jobs_db.insert_job(db_conn, sample_job)
        jobs_db.update_job_status(db_conn, "job-001", JobStatus.RUNNING)
        got = jobs_db.get_job(db_conn, "job-001")
        assert got.started_at is not None

    def test_update_succeeded_sets_completed_at(self, db_conn, sample_job):
        jobs_db.insert_job(db_conn, sample_job)
        jobs_db.update_job_status(db_conn, "job-001", JobStatus.SUCCEEDED)
        got = jobs_db.get_job(db_conn, "job-001")
        assert got.completed_at is not None

    def test_list_by_user(self, db_conn):
        for i in range(5):
            jobs_db.insert_job(db_conn, Job(
                job_id=f"job-{i}", type="transcription", user_id="user-b",
                created_at=datetime.now(timezone.utc),
            ))
        jobs_db.insert_job(db_conn, Job(
            job_id="job-other", type="transcription", user_id="user-c",
            created_at=datetime.now(timezone.utc),
        ))

        jobs, total = jobs_db.list_jobs_by_user(db_conn, "user-b")
        assert total == 5
        assert all(j.user_id == "user-b" for j in jobs)

        # pagination
        page, total = jobs_db.list_jobs_by_user(db_conn, "user-b", limit=2, offset=0)
        assert len(page) == 2
        assert total == 5

        # status filter
        jobs_db.update_job_status(db_conn, "job-0", JobStatus.SUCCEEDED)
        filtered, ftotal = jobs_db.list_jobs_by_user(db_conn, "user-b", status="succeeded")
        assert ftotal == 1
        assert filtered[0].job_id == "job-0"

    def test_count_active_jobs(self, db_conn):
        for i, st in enumerate([JobStatus.PENDING, JobStatus.RUNNING, JobStatus.SUCCEEDED]):
            jobs_db.insert_job(db_conn, Job(
                job_id=f"job-a{i}", type="transcription", user_id="user-x",
                status=st, created_at=datetime.now(timezone.utc),
            ))
        assert jobs_db.count_active_jobs_for_user(db_conn, "user-x") == 2


# =============================================
# Steps CRUD tests
# =============================================

class TestStepsCRUD:
    def _insert_parent_job(self, db_conn):
        jobs_db.insert_job(db_conn, Job(
            job_id="job-001", type="transcription", user_id="user-a",
            created_at=datetime.now(timezone.utc),
        ))

    def test_insert_and_get(self, db_conn, sample_step):
        self._insert_parent_job(db_conn)
        jobs_db.insert_step(db_conn, sample_step)
        got = jobs_db.get_step(db_conn, "step-001")
        assert got is not None
        assert got.step_id == "step-001"
        assert got.type == "preprocess"
        assert got.status == StepStatus.QUEUED

    def test_insert_batch(self, db_conn):
        self._insert_parent_job(db_conn)
        steps = [
            JobStep(
                step_id=f"step-b{i}", job_id="job-001",
                type="asr_segment", name=f"asr-{i}",
                created_at=datetime.now(timezone.utc),
                shard_index=i, shard_total=3,
            )
            for i in range(3)
        ]
        jobs_db.insert_steps_batch(db_conn, steps)
        result = jobs_db.list_steps_by_job(db_conn, "job-001")
        assert len(result) == 3

    def test_update_status(self, db_conn, sample_step):
        self._insert_parent_job(db_conn)
        jobs_db.insert_step(db_conn, sample_step)
        ok = jobs_db.update_step_status(
            db_conn, "step-001", StepStatus.RUNNING,
            worker_id="w-01", progress=0.3, increment_retry=True,
        )
        assert ok
        got = jobs_db.get_step(db_conn, "step-001")
        assert got.status == StepStatus.RUNNING
        assert got.worker_id == "w-01"
        assert got.progress == 0.3
        assert got.retry_count == 1

    def test_list_by_job(self, db_conn):
        self._insert_parent_job(db_conn)
        for i in range(3):
            jobs_db.insert_step(db_conn, JobStep(
                step_id=f"step-j{i}", job_id="job-001",
                type="preprocess", name=f"pre-{i}",
                created_at=datetime.now(timezone.utc),
            ))
        result = jobs_db.list_steps_by_job(db_conn, "job-001")
        assert len(result) == 3

    def test_list_by_status(self, db_conn):
        self._insert_parent_job(db_conn)
        jobs_db.insert_step(db_conn, JobStep(
            step_id="step-q", job_id="job-001", type="preprocess", name="q",
            status=StepStatus.QUEUED, created_at=datetime.now(timezone.utc),
        ))
        jobs_db.insert_step(db_conn, JobStep(
            step_id="step-r", job_id="job-001", type="preprocess", name="r",
            status=StepStatus.RUNNING, created_at=datetime.now(timezone.utc),
        ))
        queued = jobs_db.list_steps_by_status(db_conn, "queued")
        assert len(queued) == 1
        assert queued[0].step_id == "step-q"

    def test_lease_next_step(self, db_conn):
        self._insert_parent_job(db_conn)
        jobs_db.insert_step(db_conn, JobStep(
            step_id="step-lo", job_id="job-001", type="preprocess", name="lo",
            created_at=datetime.now(timezone.utc),
        ))
        # lease
        leased = jobs_db.lease_next_step(db_conn, "w-01", ["preprocess"], 0)
        assert leased is not None
        assert leased.status == StepStatus.LEASED
        assert leased.worker_id == "w-01"
        assert leased.leased_at is not None

        # no more queued steps
        again = jobs_db.lease_next_step(db_conn, "w-02", ["preprocess"], 0)
        assert again is None

    def test_lease_next_step_priority_ordering(self, db_conn):
        """Higher priority job (lower number) steps are leased first."""
        jobs_db.insert_job(db_conn, Job(
            job_id="job-lo", type="transcription", user_id="u",
            priority=100, created_at=datetime.now(timezone.utc),
        ))
        jobs_db.insert_job(db_conn, Job(
            job_id="job-hi", type="transcription", user_id="u",
            priority=10, created_at=datetime.now(timezone.utc),
        ))
        jobs_db.insert_step(db_conn, JobStep(
            step_id="step-lo", job_id="job-lo", type="merge", name="lo",
            created_at=datetime.now(timezone.utc),
        ))
        jobs_db.insert_step(db_conn, JobStep(
            step_id="step-hi", job_id="job-hi", type="merge", name="hi",
            created_at=datetime.now(timezone.utc),
        ))
        leased = jobs_db.lease_next_step(db_conn, "w-01", ["merge"], 0)
        assert leased.step_id == "step-hi"

    def test_lease_next_step_empty_capabilities(self, db_conn):
        result = jobs_db.lease_next_step(db_conn, "w-01", [], 0)
        assert result is None


# =============================================
# Artifacts CRUD tests
# =============================================

class TestArtifactsCRUD:
    def _seed(self, db_conn):
        jobs_db.insert_job(db_conn, Job(
            job_id="job-001", type="transcription", user_id="u",
            created_at=datetime.now(timezone.utc),
        ))
        jobs_db.insert_step(db_conn, JobStep(
            step_id="step-001", job_id="job-001", type="preprocess", name="pre",
            created_at=datetime.now(timezone.utc),
        ))

    def test_insert_and_get_by_step(self, db_conn):
        self._seed(db_conn)
        art = Artifact(
            artifact_id="art-001", step_id="step-001", job_id="job-001",
            name="output.wav", uri="s3://bucket/output.wav",
            content_hash="abc123", size_bytes=1024,
            created_at=datetime.now(timezone.utc),
        )
        jobs_db.insert_artifact(db_conn, art)
        result = jobs_db.get_artifacts_by_step(db_conn, "step-001")
        assert len(result) == 1
        assert result[0].artifact_id == "art-001"
        assert result[0].uri == "s3://bucket/output.wav"

    def test_get_by_job(self, db_conn):
        self._seed(db_conn)
        for i in range(2):
            jobs_db.insert_artifact(db_conn, Artifact(
                artifact_id=f"art-{i}", step_id="step-001", job_id="job-001",
                name=f"out-{i}.wav", uri=f"s3://b/out-{i}.wav",
                created_at=datetime.now(timezone.utc),
            ))
        result = jobs_db.get_artifacts_by_job(db_conn, "job-001")
        assert len(result) == 2


# =============================================
# Attempts CRUD tests
# =============================================

class TestAttemptsCRUD:
    def _seed(self, db_conn):
        jobs_db.insert_job(db_conn, Job(
            job_id="job-001", type="transcription", user_id="u",
            created_at=datetime.now(timezone.utc),
        ))
        jobs_db.insert_step(db_conn, JobStep(
            step_id="step-001", job_id="job-001", type="preprocess", name="pre",
            created_at=datetime.now(timezone.utc),
        ))

    def test_insert_and_list(self, db_conn):
        self._seed(db_conn)
        for i in range(2):
            jobs_db.insert_attempt(db_conn, Attempt(
                attempt_id=f"att-{i}", step_id="step-001", worker_id=f"w-{i}",
                started_at=datetime.now(timezone.utc),
            ))
        result = jobs_db.list_attempts_by_step(db_conn, "step-001")
        assert len(result) == 2
        assert result[0].status == AttemptStatus.RUNNING

    def test_update_attempt(self, db_conn):
        self._seed(db_conn)
        jobs_db.insert_attempt(db_conn, Attempt(
            attempt_id="att-u", step_id="step-001", worker_id="w-0",
            started_at=datetime.now(timezone.utc),
        ))
        ok = jobs_db.update_attempt(db_conn, "att-u", AttemptStatus.FAILED, error="OOM")
        assert ok
        result = jobs_db.list_attempts_by_step(db_conn, "step-001")
        assert result[0].status == AttemptStatus.FAILED
        assert result[0].error == "OOM"
        assert result[0].completed_at is not None


# =============================================
# Workers CRUD tests
# =============================================

class TestWorkersCRUD:
    def _make_worker(self, wid="w-01"):
        return Worker(
            worker_id=wid,
            resource_profile="gpu-medium",
            capabilities=["preprocess", "asr_segment"],
            max_concurrent_tasks=2,
            available_slots=2,
            hardware=HardwareInfo(gpu_model="A100", gpu_vram_mb=40960, cpu_cores=8, ram_mb=65536),
        )

    def test_upsert_and_get(self, db_conn):
        jobs_db.upsert_worker(db_conn, self._make_worker())
        got = jobs_db.get_worker(db_conn, "w-01")
        assert got is not None
        assert got.worker_id == "w-01"
        assert got.resource_profile == "gpu-medium"
        assert "preprocess" in got.capabilities
        assert got.hardware.gpu_model == "A100"

        # upsert overwrites
        w2 = self._make_worker()
        w2.max_concurrent_tasks = 4
        w2.available_slots = 4
        jobs_db.upsert_worker(db_conn, w2)
        got2 = jobs_db.get_worker(db_conn, "w-01")
        assert got2.max_concurrent_tasks == 4

    def test_update_heartbeat(self, db_conn):
        jobs_db.upsert_worker(db_conn, self._make_worker())
        ok = jobs_db.update_worker_heartbeat(
            db_conn, "w-01", available_slots=1,
            active_steps=["step-x"], memory_usage=0.6, gpu_usage=0.9,
        )
        assert ok
        got = jobs_db.get_worker(db_conn, "w-01")
        assert got.available_slots == 1
        assert got.memory_usage == 0.6
        assert got.gpu_usage == 0.9
        assert "step-x" in got.active_steps
        # slots=1 > 0 → idle
        assert got.status == WorkerStatus.IDLE

    def test_update_heartbeat_busy(self, db_conn):
        jobs_db.upsert_worker(db_conn, self._make_worker())
        jobs_db.update_worker_heartbeat(db_conn, "w-01", 0, ["s1", "s2"])
        got = jobs_db.get_worker(db_conn, "w-01")
        assert got.status == WorkerStatus.BUSY

    def test_list_workers(self, db_conn):
        jobs_db.upsert_worker(db_conn, self._make_worker("w-01"))
        jobs_db.upsert_worker(db_conn, self._make_worker("w-02"))
        all_w = jobs_db.list_workers(db_conn)
        assert len(all_w) == 2

        idle = jobs_db.list_workers(db_conn, status="idle")
        assert len(idle) == 2

    def test_mark_offline(self, db_conn):
        jobs_db.upsert_worker(db_conn, self._make_worker())
        jobs_db.mark_worker_offline(db_conn, "w-01")
        got = jobs_db.get_worker(db_conn, "w-01")
        assert got.status == WorkerStatus.OFFLINE
        assert got.available_slots == 0

    def test_delete_worker(self, db_conn):
        jobs_db.upsert_worker(db_conn, self._make_worker())
        assert jobs_db.delete_worker(db_conn, "w-01")
        assert jobs_db.get_worker(db_conn, "w-01") is None
        assert not jobs_db.delete_worker(db_conn, "w-01")
