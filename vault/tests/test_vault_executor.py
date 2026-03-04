"""Tests for VaultStepExecutor — vault-side LLM step execution."""

import pytest

from hemory_vault.orchestrator import db as jobs_db
from hemory_vault.orchestrator.engine import OrchestratorEngine
from hemory_vault.orchestrator.models import StepStatus
from hemory_vault.orchestrator.profiles import STEP_TYPE_REGISTRY


@pytest.fixture
def db_conn(tmp_path):
    conn = jobs_db.init_jobs_db(tmp_path / ".jobs.db")
    yield conn
    conn.close()


@pytest.fixture
def engine(db_conn):
    return OrchestratorEngine(db_conn)


class TestStepTypeRegistration:
    def test_llm_process_registered(self):
        cfg = STEP_TYPE_REGISTRY.get("llm_process")
        assert cfg is not None
        assert cfg.execution == "vault"
        assert cfg.provider == "hemory_llm"

    def test_content_enrichment_registered(self):
        cfg = STEP_TYPE_REGISTRY.get("content_enrichment")
        assert cfg is not None
        assert cfg.execution == "vault"

    def test_image_generation_registered(self):
        cfg = STEP_TYPE_REGISTRY.get("image_generation")
        assert cfg is not None
        assert cfg.execution == "vault"
        assert cfg.provider == "hemory_image"

    def test_conversation_segmentation_updated(self):
        cfg = STEP_TYPE_REGISTRY.get("conversation_segmentation")
        assert cfg is not None
        assert cfg.execution == "vault"
        assert cfg.provider == "hemory_llm"

    def test_legacy_steps_still_worker(self):
        for name in ["preprocess", "asr_segment", "merge", "voiceprint"]:
            cfg = STEP_TYPE_REGISTRY.get(name)
            assert cfg is not None
            assert cfg.execution == "worker"


class TestEngineVaultExecutorIntegration:
    def test_engine_has_vault_executor_slot(self, engine):
        assert engine._vault_executor is None

    def test_set_vault_executor(self, engine):
        class MockExecutor:
            pass
        engine.set_vault_executor(MockExecutor())
        assert engine._vault_executor is not None

    def test_audio_processing_dag_has_vault_step(self, engine, db_conn):
        """conversation_segmentation step in audio_processing DAG should be vault-executed."""
        job = engine.create_job_dag(
            "audio_processing", "user1", {"audio_uri": "test.m4a"},
        )
        steps = jobs_db.list_steps_by_job(db_conn, job.job_id)
        seg_step = next(s for s in steps if s.type == "conversation_segmentation")
        cfg = STEP_TYPE_REGISTRY[seg_step.type]
        assert cfg.execution == "vault"
