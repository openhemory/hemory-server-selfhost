"""Tests for orchestrator DAG engine."""

import pytest

from hemory_vault.orchestrator import db as jobs_db
from hemory_vault.orchestrator.engine import (
    DagStepTemplate,
    DagTemplate,
    OrchestratorEngine,
    get_dag_template,
    register_dag,
)
from hemory_vault.orchestrator.models import JobStatus, StepStatus


# =============================================
# Fixtures
# =============================================

@pytest.fixture
def db_conn(tmp_path):
    conn = jobs_db.init_jobs_db(tmp_path / ".jobs.db")
    yield conn
    conn.close()


@pytest.fixture
def engine(db_conn):
    return OrchestratorEngine(db_conn)


def _steps_by_name(conn, job_id) -> dict:
    steps = jobs_db.list_steps_by_job(conn, job_id)
    return {s.name: s for s in steps}


# =============================================
# DagTemplateRegistry
# =============================================

class TestDagTemplateRegistry:
    def test_get_transcription_template(self):
        t = get_dag_template("transcription")
        assert t is not None
        assert t.job_type == "transcription"
        names = [s.name for s in t.steps]
        assert "preprocess" in names
        assert "asr_segment" in names

    def test_get_unknown_returns_none(self):
        assert get_dag_template("nonexistent_type_xyz") is None

    def test_register_custom_template(self):
        tpl = DagTemplate(
            job_type="custom_test_dag",
            steps=[DagStepTemplate(name="only_step", step_type="preprocess")],
        )
        register_dag(tpl)
        assert get_dag_template("custom_test_dag") is tpl


# =============================================
# CreateJobDag
# =============================================

class TestCreateJobDag:
    def test_creates_job_and_steps(self, engine, db_conn):
        job = engine.create_job_dag("transcription", "u1", {"file": "a.wav"})
        assert job.status == JobStatus.PENDING or job.status == JobStatus.RUNNING
        steps = jobs_db.list_steps_by_job(db_conn, job.job_id)
        assert len(steps) == 4
        types = {s.type for s in steps}
        assert types == {"preprocess", "asr_segment", "merge", "voiceprint"}

    def test_unknown_type_raises(self, engine):
        with pytest.raises(ValueError, match="Unknown job type"):
            engine.create_job_dag("nonexistent", "u1", {})

    def test_steps_have_correct_dependencies(self, engine, db_conn):
        job = engine.create_job_dag("transcription", "u1", {})
        by_name = _steps_by_name(db_conn, job.job_id)

        assert by_name["preprocess"].depends_on == []
        assert by_name["asr_segment"].depends_on == [by_name["preprocess"].step_id]
        assert by_name["merge"].depends_on == [by_name["asr_segment"].step_id]
        assert by_name["voiceprint"].depends_on == [by_name["preprocess"].step_id]

    def test_fan_out_placeholder_created(self, engine, db_conn):
        job = engine.create_job_dag("transcription", "u1", {})
        by_name = _steps_by_name(db_conn, job.job_id)
        asr = by_name["asr_segment"]
        assert asr.params["_fan_out"] is True
        assert asr.params["_placeholder"] is True

    def test_fan_in_step_created(self, engine, db_conn):
        job = engine.create_job_dag("transcription", "u1", {})
        by_name = _steps_by_name(db_conn, job.job_id)
        merge = by_name["merge"]
        assert merge.params["_fan_in"] is True

    def test_first_step_is_ready(self, engine, db_conn):
        job = engine.create_job_dag("transcription", "u1", {})
        ready = engine.check_ready_steps(job.job_id)
        ready_names = {s.name for s in ready}
        assert "preprocess" in ready_names


# =============================================
# CheckReadySteps
# =============================================

class TestCheckReadySteps:
    def test_initial_ready_steps(self, engine, db_conn):
        job = engine.create_job_dag("transcription", "u1", {})
        ready = engine.check_ready_steps(job.job_id)
        ready_names = {s.name for s in ready}
        assert "preprocess" in ready_names
        assert "asr_segment" not in ready_names
        assert "merge" not in ready_names

    def test_after_preprocess_succeeds(self, engine, db_conn):
        job = engine.create_job_dag("transcription", "u1", {})
        by_name = _steps_by_name(db_conn, job.job_id)

        jobs_db.update_step_status(db_conn, by_name["preprocess"].step_id, StepStatus.SUCCEEDED)

        ready = engine.check_ready_steps(job.job_id)
        ready_names = {s.name for s in ready}
        assert "voiceprint" in ready_names
        assert "asr_segment" in ready_names  # placeholder becomes ready
        assert "merge" not in ready_names


# =============================================
# FanOut
# =============================================

class TestFanOut:
    def test_expand_fan_out(self, engine, db_conn):
        job = engine.create_job_dag("transcription", "u1", {})
        by_name = _steps_by_name(db_conn, job.job_id)
        placeholder_id = by_name["asr_segment"].step_id

        jobs_db.update_step_status(db_conn, by_name["preprocess"].step_id, StepStatus.SUCCEEDED)

        shards = engine.expand_fan_out_for_step(placeholder_id, 3)
        assert len(shards) == 3

        placeholder = jobs_db.get_step(db_conn, placeholder_id)
        assert placeholder.status == StepStatus.SUCCEEDED

    def test_fan_in_depends_updated(self, engine, db_conn):
        job = engine.create_job_dag("transcription", "u1", {})
        by_name = _steps_by_name(db_conn, job.job_id)
        placeholder_id = by_name["asr_segment"].step_id

        jobs_db.update_step_status(db_conn, by_name["preprocess"].step_id, StepStatus.SUCCEEDED)

        shards = engine.expand_fan_out_for_step(placeholder_id, 3)
        shard_ids = {s.step_id for s in shards}

        merge = jobs_db.get_step(db_conn, by_name["merge"].step_id)
        assert set(merge.depends_on) == shard_ids

    def test_shard_params_applied(self, engine, db_conn):
        job = engine.create_job_dag("transcription", "u1", {})
        by_name = _steps_by_name(db_conn, job.job_id)
        placeholder_id = by_name["asr_segment"].step_id

        jobs_db.update_step_status(db_conn, by_name["preprocess"].step_id, StepStatus.SUCCEEDED)

        shard_params = [
            {"offset": 0, "length": 30},
            {"offset": 30, "length": 30},
        ]
        shards = engine.expand_fan_out_for_step(placeholder_id, 2, shard_params=shard_params)
        assert shards[0].params["offset"] == 0
        assert shards[0].params["segment_index"] == 0
        assert shards[1].params["offset"] == 30
        assert shards[1].params["segment_index"] == 1


# =============================================
# FanIn
# =============================================

class TestFanIn:
    def _setup_shards(self, engine, db_conn):
        job = engine.create_job_dag("transcription", "u1", {})
        by_name = _steps_by_name(db_conn, job.job_id)
        jobs_db.update_step_status(db_conn, by_name["preprocess"].step_id, StepStatus.SUCCEEDED)
        shards = engine.expand_fan_out_for_step(by_name["asr_segment"].step_id, 3)
        merge_id = by_name["merge"].step_id
        return job, shards, merge_id

    def test_fan_in_not_ready_until_all_shards_done(self, engine, db_conn):
        job, shards, merge_id = self._setup_shards(engine, db_conn)

        jobs_db.update_step_status(db_conn, shards[0].step_id, StepStatus.SUCCEEDED)
        jobs_db.update_step_status(db_conn, shards[1].step_id, StepStatus.SUCCEEDED)
        # shard[2] still queued

        ready = engine.check_ready_steps(job.job_id)
        ready_ids = {s.step_id for s in ready}
        assert merge_id not in ready_ids

    def test_fan_in_ready_when_all_shards_succeeded(self, engine, db_conn):
        job, shards, merge_id = self._setup_shards(engine, db_conn)

        for s in shards:
            jobs_db.update_step_status(db_conn, s.step_id, StepStatus.SUCCEEDED)

        ready = engine.check_ready_steps(job.job_id)
        ready_ids = {s.step_id for s in ready}
        assert merge_id in ready_ids


# =============================================
# JobCompletion
# =============================================

class TestJobCompletion:
    def _complete_all_steps(self, engine, db_conn):
        job = engine.create_job_dag("transcription", "u1", {})
        by_name = _steps_by_name(db_conn, job.job_id)

        # preprocess
        jobs_db.update_step_status(db_conn, by_name["preprocess"].step_id, StepStatus.SUCCEEDED)
        engine.on_step_complete(by_name["preprocess"].step_id)

        # expand fan-out
        shards = engine.expand_fan_out_for_step(by_name["asr_segment"].step_id, 2)
        for s in shards:
            jobs_db.update_step_status(db_conn, s.step_id, StepStatus.SUCCEEDED)
            engine.on_step_complete(s.step_id)

        # merge
        jobs_db.update_step_status(db_conn, by_name["merge"].step_id, StepStatus.SUCCEEDED)
        engine.on_step_complete(by_name["merge"].step_id)

        # voiceprint
        jobs_db.update_step_status(db_conn, by_name["voiceprint"].step_id, StepStatus.SUCCEEDED)
        engine.on_step_complete(by_name["voiceprint"].step_id)

        return job

    def test_all_succeeded_marks_job_succeeded(self, engine, db_conn):
        job = self._complete_all_steps(engine, db_conn)
        updated = jobs_db.get_job(db_conn, job.job_id)
        assert updated.status == JobStatus.SUCCEEDED

    def test_permanent_failure_marks_job_failed(self, engine, db_conn):
        job = engine.create_job_dag("transcription", "u1", {})
        by_name = _steps_by_name(db_conn, job.job_id)

        step = by_name["preprocess"]
        # Exhaust retries then fail
        for _ in range(step.max_retries):
            jobs_db.update_step_status(db_conn, step.step_id, StepStatus.FAILED, increment_retry=True)
        engine.on_step_fail(step.step_id)

        updated = jobs_db.get_job(db_conn, job.job_id)
        assert updated.status == JobStatus.FAILED

    def test_retryable_failure_keeps_job_running(self, engine, db_conn):
        job = engine.create_job_dag("transcription", "u1", {})
        by_name = _steps_by_name(db_conn, job.job_id)

        step = by_name["preprocess"]
        # Fail once (retry_count < max_retries)
        jobs_db.update_step_status(db_conn, step.step_id, StepStatus.FAILED, increment_retry=True)
        engine.on_step_fail(step.step_id)

        updated = jobs_db.get_job(db_conn, job.job_id)
        assert updated.status == JobStatus.RUNNING


# =============================================
# JobProgress
# =============================================

class TestJobProgress:
    def test_progress_computation(self, engine, db_conn):
        job = engine.create_job_dag("transcription", "u1", {})
        by_name = _steps_by_name(db_conn, job.job_id)

        # 0 of 3 real steps succeeded (placeholder excluded)
        assert engine.compute_job_progress(job.job_id) == 0.0

        jobs_db.update_step_status(db_conn, by_name["preprocess"].step_id, StepStatus.SUCCEEDED)
        # preprocess succeeded; asr_segment is placeholder (excluded), merge + voiceprint remain
        progress = engine.compute_job_progress(job.job_id)
        assert progress == pytest.approx(1 / 3)

    def test_progress_excludes_placeholders(self, engine, db_conn):
        job = engine.create_job_dag("transcription", "u1", {})
        by_name = _steps_by_name(db_conn, job.job_id)

        # Mark placeholder as succeeded (simulating expansion)
        jobs_db.update_step_status(db_conn, by_name["asr_segment"].step_id, StepStatus.SUCCEEDED)

        # Placeholder excluded → still 0 of 3 real steps done
        progress = engine.compute_job_progress(job.job_id)
        assert progress == 0.0
