"""Tests for scheduler API endpoints and legacy compatibility."""

import json
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import AsyncMock, MagicMock, patch

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from hemory_vault.scheduler.api import create_scheduler_router
from hemory_vault.scheduler.db import init_task_db
from hemory_vault.scheduler.models import (
    Task,
    TaskPriority,
    TaskStatus,
    TaskSubmitRequest,
    WorkerRegistration,
    HardwareInfo,
)
from hemory_vault.scheduler.scheduler import TaskScheduler
from hemory_vault.scheduler.worker_pool import WorkerPool


@pytest.fixture
def db_conn(tmp_path):
    from hemory_vault.scheduler import db as task_db
    conn = task_db.init_task_db(tmp_path / ".tasks.db")
    yield conn
    conn.close()


@pytest.fixture
def mock_config(tmp_path):
    cfg = MagicMock()
    cfg.vault_data_path = tmp_path / "vault_data"
    cfg.vault_data_path.mkdir()
    cfg.task_db_path = tmp_path / ".tasks.db"
    cfg.max_concurrent_tasks_global = 100
    cfg.max_tasks_per_user = 10
    cfg.worker_heartbeat_timeout_s = 60
    cfg.task_assignment_timeout_s = 1200
    cfg.resource_profiles_order = ["cpu-only", "gpu-medium", "gpu-large"]
    cfg.ingest_secret = "test-secret"
    return cfg


@pytest.fixture
def pool(db_conn):
    return WorkerPool(db_conn, heartbeat_timeout_s=60)


@pytest.fixture
def scheduler(db_conn, pool, mock_config):
    return TaskScheduler(db_conn, pool, mock_config)


@pytest.fixture
def api_app(scheduler, pool, mock_config):
    app = FastAPI()

    # Mock JWT auth to return a fixed user
    from hemory_vault.shared.auth_middleware import AuthInfo

    async def mock_jwt():
        return AuthInfo(user_id="test-user-001", session_id="sid-001")

    router = create_scheduler_router(scheduler, pool, mock_config)
    app.include_router(router)

    # Override JWT dependency for client-facing endpoints
    from hemory_vault.shared.auth_middleware import verify_jwt_token
    app.dependency_overrides[verify_jwt_token] = mock_jwt

    return app


@pytest.fixture
def client(api_app):
    return TestClient(api_app)


@pytest.fixture
def internal_headers():
    return {"X-Ingest-Secret": "test-secret"}


# =============================================
# 10.6 POST /api/tasks
# =============================================

class TestSubmitTaskAPI:
    def test_submit_async_returns_202(self, client):
        resp = client.post("/api/tasks", json={"type": "transcription", "params": {}})
        assert resp.status_code == 202
        data = resp.json()
        assert data["status"] == "queued"
        assert data["task_id"]
        assert data["poll_url"]

    def test_submit_sync_returns_200(self, client):
        resp = client.post("/api/tasks", json={"type": "metadata_query", "params": {"q": "test"}})
        assert resp.status_code == 200
        data = resp.json()
        assert data["status"] == "completed"

    def test_submit_unknown_type_422(self, client):
        resp = client.post("/api/tasks", json={"type": "nonexistent"})
        assert resp.status_code == 422


# =============================================
# 10.7 GET /api/tasks/{id}
# =============================================

class TestGetTaskAPI:
    def test_get_own_task(self, client):
        # Submit first
        resp = client.post("/api/tasks", json={"type": "transcription"})
        task_id = resp.json()["task_id"]

        resp = client.get(f"/api/tasks/{task_id}")
        assert resp.status_code == 200
        assert resp.json()["task_id"] == task_id

    def test_get_nonexistent_404(self, client):
        resp = client.get("/api/tasks/nonexistent-id")
        assert resp.status_code == 404

    def test_get_other_user_403(self, client, scheduler, db_conn):
        # Insert a task for a different user directly via DB
        from hemory_vault.scheduler import db as tdb
        from hemory_vault.scheduler.models import Task, TaskStatus
        task = Task(
            task_id="other-user-task", type="transcription", user_id="other-user",
            status=TaskStatus.QUEUED, created_at=datetime.now(timezone.utc),
        )
        tdb.insert_task(db_conn, task)
        resp = client.get("/api/tasks/other-user-task")
        assert resp.status_code == 403


# =============================================
# 10.8 Worker register + heartbeat
# =============================================

class TestWorkerAPI:
    def test_register(self, client, internal_headers):
        resp = client.post("/internal/workers/register", json={
            "worker_id": "w-01",
            "resource_profile": "gpu-medium",
            "capabilities": ["transcription"],
            "max_concurrent_tasks": 2,
        }, headers=internal_headers)
        assert resp.status_code == 200
        assert resp.json()["registered"] is True

    def test_register_bad_profile(self, client, internal_headers):
        resp = client.post("/internal/workers/register", json={
            "worker_id": "w-bad",
            "resource_profile": "quantum-mega",
            "capabilities": ["transcription"],
            "max_concurrent_tasks": 1,
        }, headers=internal_headers)
        assert resp.status_code == 422

    def test_register_bad_capability(self, client, internal_headers):
        resp = client.post("/internal/workers/register", json={
            "worker_id": "w-bad",
            "resource_profile": "cpu-only",
            "capabilities": ["magic_task"],
            "max_concurrent_tasks": 1,
        }, headers=internal_headers)
        assert resp.status_code == 422

    def test_heartbeat(self, client, internal_headers):
        # Register first
        client.post("/internal/workers/register", json={
            "worker_id": "w-hb",
            "resource_profile": "cpu-only",
            "capabilities": ["preprocess"],
            "max_concurrent_tasks": 2,
        }, headers=internal_headers)

        resp = client.post("/internal/workers/w-hb/heartbeat", json={
            "available_slots": 1,
            "active_tasks": ["task-1"],
            "memory_usage": 0.5,
        }, headers=internal_headers)
        assert resp.status_code == 200

    def test_heartbeat_unregistered_404(self, client, internal_headers):
        resp = client.post("/internal/workers/ghost/heartbeat", json={
            "available_slots": 1,
            "active_tasks": [],
        }, headers=internal_headers)
        assert resp.status_code == 404

    def test_auth_required(self, client):
        resp = client.post("/internal/workers/register", json={
            "worker_id": "w-noauth",
            "resource_profile": "cpu-only",
            "capabilities": ["preprocess"],
            "max_concurrent_tasks": 1,
        }, headers={"X-Ingest-Secret": "wrong"})
        assert resp.status_code == 401


# =============================================
# 10.9 GET /internal/tasks/next
# =============================================

class TestTaskAssignAPI:
    def test_assign_task(self, client, internal_headers):
        # Submit a task
        client.post("/api/tasks", json={"type": "preprocess"})

        # Register worker
        client.post("/internal/workers/register", json={
            "worker_id": "w-assign",
            "resource_profile": "cpu-only",
            "capabilities": ["preprocess"],
            "max_concurrent_tasks": 2,
        }, headers=internal_headers)

        resp = client.get(
            "/internal/tasks/next",
            params={"worker_id": "w-assign", "capabilities": "preprocess"},
            headers=internal_headers,
        )
        assert resp.status_code == 200
        assert resp.json()["type"] == "preprocess"

    def test_no_tasks_204(self, client, internal_headers):
        client.post("/internal/workers/register", json={
            "worker_id": "w-empty",
            "resource_profile": "cpu-only",
            "capabilities": ["preprocess"],
            "max_concurrent_tasks": 2,
        }, headers=internal_headers)

        resp = client.get(
            "/internal/tasks/next",
            params={"worker_id": "w-empty", "capabilities": "preprocess"},
            headers=internal_headers,
        )
        assert resp.status_code == 204


# =============================================
# 10.10 Legacy API deprecation headers
# =============================================

class TestLegacyDeprecation:
    def _create_legacy_app(self, tmp_path):
        """Create full app with legacy endpoints for deprecation testing."""
        with patch("hemory_vault.ingest.api.load_config") as mock_cfg:
            cfg = mock_cfg.return_value
            cfg.vault_data_path = tmp_path / "vault_data"
            cfg.vault_data_path.mkdir(parents=True, exist_ok=True)
            cfg.storage_backend = "local"
            cfg.jwt_auth_enabled = False
            cfg.ingest_secret = None
            cfg.voiceprint_enabled = False
            cfg.summarize_enabled = False
            cfg.router_jwks_url = ""
            cfg.session_validate_enabled = False
            cfg.registration_enabled = False
            cfg.task_db_path = tmp_path / ".tasks.db"
            cfg.max_concurrent_tasks_global = 100
            cfg.max_tasks_per_user = 10
            cfg.worker_heartbeat_timeout_s = 60
            cfg.task_assignment_timeout_s = 1200
            cfg.resource_profiles_order = ["cpu-only", "gpu-medium", "gpu-large"]
            cfg.jobs_db_path = tmp_path / ".jobs.db"
            cfg.max_concurrent_jobs_global = 100
            cfg.max_jobs_per_user = 10
            cfg.step_lease_timeout_s = 1200
            cfg.azure_asr_max_concurrent = 5
            cfg.azure_asr_circuit_breaker_threshold = 5
            cfg.azure_asr_circuit_breaker_cooldown_s = 60
            cfg.asr_service_max_concurrent = 5
            cfg.asr_service_circuit_breaker_threshold = 5
            cfg.asr_service_circuit_breaker_cooldown_s = 60
            cfg.llm_max_concurrent = 10
            cfg.llm_circuit_breaker_threshold = 5
            cfg.llm_circuit_breaker_cooldown_s = 30
            cfg.host = "0.0.0.0"
            cfg.port = 8034

            from hemory_vault.ingest.api import create_app
            app = create_app()
            return TestClient(app)

    def test_list_tasks_deprecation_header(self, tmp_path):
        client = self._create_legacy_app(tmp_path)
        resp = client.get("/ingest/tasks", params={"status": "pending"})
        assert resp.status_code == 200
        assert resp.headers.get("Deprecation") == "true"

    def test_claim_deprecation_header(self, tmp_path):
        client = self._create_legacy_app(tmp_path)
        # Create test audio metadata
        user_id = "test_user"
        base_name = "20260226_140000"
        audio_dir = tmp_path / "vault_data" / user_id / "audio" / "2026" / "0226"
        audio_dir.mkdir(parents=True)
        meta = {
            "schemaVersion": 1, "sessionId": base_name,
            "sessionStartTime": "2026-02-26T14:00:00Z",
            "segments": [{"segmentIndex": 0, "fileName": f"{base_name}.aac",
                          "createdAt": "2026-02-26T14:00:00Z", "duration": 60,
                          "fileSize": 1024, "status": "completed"}],
            "processing": {"status": "pending", "worker_id": None,
                           "claimed_at": None, "last_heartbeat": None,
                           "completed_at": None, "error": None},
        }
        (audio_dir / f"{base_name}.json").write_text(json.dumps(meta))

        resp = client.post(
            f"/ingest/tasks/{user_id}/{base_name}/claim",
            json={"worker_id": "w-test"},
        )
        assert resp.status_code == 200
        assert resp.headers.get("Deprecation") == "true"
