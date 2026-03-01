"""Tests for orchestrator API endpoints (client-facing + internal)."""

from datetime import datetime, timezone
from unittest.mock import MagicMock

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from hemory_vault.orchestrator.api import create_orchestrator_router
from hemory_vault.orchestrator.circuit_breaker import CircuitBreakerRegistry
from hemory_vault.orchestrator.db import init_jobs_db
from hemory_vault.orchestrator.engine import OrchestratorEngine
from hemory_vault.orchestrator.models import WorkerRegistration
from hemory_vault.orchestrator.scheduler import OrchestratorWorkerPool, StepScheduler
from hemory_vault.shared.auth_middleware import AuthInfo, verify_jwt_token


# =============================================
# Fixtures
# =============================================

@pytest.fixture
def db_conn(tmp_path):
    conn = init_jobs_db(tmp_path / ".jobs.db")
    yield conn
    conn.close()


@pytest.fixture
def mock_config():
    cfg = MagicMock()
    cfg.step_lease_timeout_s = 1200
    cfg.max_jobs_per_user = 10
    cfg.max_concurrent_jobs_global = 100
    cfg.worker_heartbeat_timeout_s = 60
    cfg.ingest_secret = None  # disable internal auth
    return cfg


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
def scheduler(db_conn, engine, pool, breakers, mock_config):
    return StepScheduler(db_conn, engine, pool, breakers, mock_config)


@pytest.fixture
def api_app(scheduler, engine, pool, mock_config):
    app = FastAPI()

    async def mock_jwt():
        return AuthInfo(user_id="test-user", session_id="sid-001")

    router = create_orchestrator_router(scheduler, engine, pool, mock_config)
    app.include_router(router)
    app.dependency_overrides[verify_jwt_token] = mock_jwt
    return app


@pytest.fixture
def client(api_app):
    return TestClient(api_app)


# =============================================
# TestClientJobAPI
# =============================================

class TestClientJobAPI:
    def test_create_job(self, client):
        resp = client.post("/api/jobs", json={"type": "transcription", "params": {}})
        assert resp.status_code == 202
        data = resp.json()
        assert data["job_id"]
        assert data["status"] == "pending"

    def test_get_job(self, client):
        resp = client.post("/api/jobs", json={"type": "transcription"})
        job_id = resp.json()["job_id"]
        resp = client.get(f"/api/jobs/{job_id}")
        assert resp.status_code == 200
        data = resp.json()
        assert data["job_id"] == job_id
        assert len(data["steps"]) > 0

    def test_list_jobs(self, client):
        client.post("/api/jobs", json={"type": "transcription"})
        client.post("/api/jobs", json={"type": "transcription"})
        resp = client.get("/api/jobs")
        assert resp.status_code == 200
        data = resp.json()
        assert data["total"] == 2
        assert len(data["jobs"]) == 2

    def test_cancel_job(self, client):
        resp = client.post("/api/jobs", json={"type": "transcription"})
        job_id = resp.json()["job_id"]
        resp = client.post(f"/api/jobs/{job_id}/cancel")
        assert resp.status_code == 200
        assert resp.json()["status"] == "canceled"

    def test_create_job_unknown_type(self, client):
        resp = client.post("/api/jobs", json={"type": "nonexistent"})
        assert resp.status_code == 422


# =============================================
# TestInternalWorkerAPI
# =============================================

class TestInternalWorkerAPI:
    def test_register_worker(self, client):
        resp = client.post("/internal/orchestrator/workers/register", json={
            "worker_id": "w-01",
            "resource_profile": "gpu-medium",
            "capabilities": ["preprocess", "asr_segment"],
            "max_concurrent_tasks": 2,
        })
        assert resp.status_code == 200
        assert resp.json()["registered"] is True

    def test_heartbeat(self, client):
        client.post("/internal/orchestrator/workers/register", json={
            "worker_id": "w-hb",
            "resource_profile": "cpu-only",
            "capabilities": ["preprocess"],
            "max_concurrent_tasks": 2,
        })
        resp = client.post("/internal/orchestrator/workers/w-hb/heartbeat", json={
            "available_slots": 1,
            "active_steps": ["step-1"],
            "memory_usage": 0.5,
        })
        assert resp.status_code == 200
        assert resp.json()["ok"] is True

    def test_unregister(self, client):
        client.post("/internal/orchestrator/workers/register", json={
            "worker_id": "w-del",
            "resource_profile": "cpu-only",
            "capabilities": ["preprocess"],
            "max_concurrent_tasks": 1,
        })
        resp = client.delete("/internal/orchestrator/workers/w-del")
        assert resp.status_code == 200
        assert resp.json()["ok"] is True


# =============================================
# TestInternalStepAPI
# =============================================

class TestInternalStepAPI:
    def _setup_worker_and_job(self, client):
        """Register a worker and create a job, return job_id."""
        client.post("/internal/orchestrator/workers/register", json={
            "worker_id": "w-step",
            "resource_profile": "gpu-medium",
            "capabilities": ["preprocess", "asr_segment"],
            "max_concurrent_tasks": 4,
        })
        resp = client.post("/api/jobs", json={"type": "transcription"})
        return resp.json()["job_id"]

    def test_lease_step(self, client):
        self._setup_worker_and_job(client)
        resp = client.get(
            "/internal/orchestrator/steps/lease",
            params={"worker_id": "w-step", "capabilities": "preprocess"},
        )
        assert resp.status_code == 200
        data = resp.json()
        assert data["step_id"]
        assert data["type"] == "preprocess"

    def test_lease_step_no_work_204(self, client):
        client.post("/internal/orchestrator/workers/register", json={
            "worker_id": "w-empty",
            "resource_profile": "cpu-only",
            "capabilities": ["preprocess"],
            "max_concurrent_tasks": 2,
        })
        resp = client.get(
            "/internal/orchestrator/steps/lease",
            params={"worker_id": "w-empty", "capabilities": "preprocess"},
        )
        assert resp.status_code == 204

    def test_step_progress(self, client):
        self._setup_worker_and_job(client)
        lease_resp = client.get(
            "/internal/orchestrator/steps/lease",
            params={"worker_id": "w-step", "capabilities": "preprocess"},
        )
        step_id = lease_resp.json()["step_id"]
        resp = client.post(f"/internal/orchestrator/steps/{step_id}/progress", json={
            "worker_id": "w-step",
            "progress": 0.5,
            "message": "halfway",
        })
        assert resp.status_code == 200
        assert resp.json()["ok"] is True

    def test_step_complete(self, client):
        self._setup_worker_and_job(client)
        lease_resp = client.get(
            "/internal/orchestrator/steps/lease",
            params={"worker_id": "w-step", "capabilities": "preprocess"},
        )
        step_id = lease_resp.json()["step_id"]
        resp = client.post(f"/internal/orchestrator/steps/{step_id}/complete", json={
            "worker_id": "w-step",
            "output_artifacts": [
                {"name": "audio.wav", "uri": "file:///tmp/audio.wav"},
            ],
        })
        assert resp.status_code == 200
        assert resp.json()["ok"] is True

    def test_step_fail(self, client):
        self._setup_worker_and_job(client)
        lease_resp = client.get(
            "/internal/orchestrator/steps/lease",
            params={"worker_id": "w-step", "capabilities": "preprocess"},
        )
        step_id = lease_resp.json()["step_id"]
        resp = client.post(f"/internal/orchestrator/steps/{step_id}/fail", json={
            "worker_id": "w-step",
            "error": "out of memory",
            "retryable": True,
        })
        assert resp.status_code == 200
        assert resp.json()["ok"] is True
