"""Tests for dual auth (JWT + X-Ingest-Secret) on Worker endpoints."""

from __future__ import annotations

import pytest
from pathlib import Path
from unittest.mock import patch

from fastapi.testclient import TestClient

from hemory_vault.core_data.filesystem import (
    init_user_space,
    write_audio_metadata,
)
from hemory_vault.ingest.api import create_app
from hemory_vault.shared.storage.local import LocalStorageBackend


USER_ID = "user_abc123"
BASE_NAME = "20260222_143000"
INGEST_SECRET = "test-secret-456"


def _make_audio_metadata(base_name: str, session_start: str) -> dict:
    return {
        "schemaVersion": 1,
        "sessionId": base_name,
        "sessionStartTime": session_start,
        "segments": [
            {"segmentIndex": 0, "status": "completed", "duration": 600},
        ],
        "processing": {"status": "pending"},
    }


@pytest.fixture
def dual_auth_client(tmp_path):
    """Client with JWT + dual auth enabled."""
    with patch("hemory_vault.ingest.api.load_config") as mock_config:
        cfg = mock_config.return_value
        cfg.vault_data_path = tmp_path
        cfg.storage_backend = "local"
        cfg.jwt_auth_enabled = True
        cfg.ingest_secret = INGEST_SECRET
        cfg.voiceprint_enabled = False
        cfg.summarize_enabled = False
        cfg.router_jwks_url = "https://example.com/.well-known/jwks.json"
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

        app = create_app()
        yield TestClient(app), tmp_path


class TestDualAuthOnTaskEndpoints:
    """Test that Worker can use X-Ingest-Secret on task endpoints when JWT is enabled."""

    def test_list_tasks_with_ingest_secret(self, dual_auth_client) -> None:
        """Worker can list tasks with X-Ingest-Secret."""
        test_client, data_path = dual_auth_client
        backend = LocalStorageBackend(data_path)
        
        # Setup: create a pending task
        init_user_space(backend, USER_ID)
        write_audio_metadata(
            backend, USER_ID, BASE_NAME,
            _make_audio_metadata(BASE_NAME, "2026-02-22T14:30:00Z")
        )

        # Worker calls with X-Ingest-Secret
        resp = test_client.get(
            "/ingest/tasks?status=pending&limit=10",
            headers={"X-Ingest-Secret": INGEST_SECRET},
        )
        
        assert resp.status_code == 200
        data = resp.json()
        assert data["total"] >= 1
        assert any(t["base_name"] == BASE_NAME for t in data["tasks"])

    def test_claim_task_with_ingest_secret(self, dual_auth_client) -> None:
        """Worker can claim tasks with X-Ingest-Secret."""
        test_client, data_path = dual_auth_client
        backend = LocalStorageBackend(data_path)
        
        init_user_space(backend, USER_ID)
        write_audio_metadata(
            backend, USER_ID, BASE_NAME,
            _make_audio_metadata(BASE_NAME, "2026-02-22T14:30:00Z")
        )

        task_id = f"{USER_ID}/{BASE_NAME}"
        resp = test_client.post(
            f"/ingest/tasks/{task_id}/claim",
            json={"worker_id": "worker-001"},
            headers={"X-Ingest-Secret": INGEST_SECRET},
        )
        
        assert resp.status_code == 200
        assert resp.json()["processing"]["worker_id"] == "worker-001"

    def test_heartbeat_with_ingest_secret(self, dual_auth_client) -> None:
        """Worker can send heartbeat with X-Ingest-Secret."""
        test_client, data_path = dual_auth_client
        backend = LocalStorageBackend(data_path)
        
        init_user_space(backend, USER_ID)
        write_audio_metadata(
            backend, USER_ID, BASE_NAME,
            _make_audio_metadata(BASE_NAME, "2026-02-22T14:30:00Z")
        )

        task_id = f"{USER_ID}/{BASE_NAME}"
        
        # Claim first
        test_client.post(
            f"/ingest/tasks/{task_id}/claim",
            json={"worker_id": "worker-001"},
            headers={"X-Ingest-Secret": INGEST_SECRET},
        )

        # Heartbeat
        resp = test_client.post(
            f"/ingest/tasks/{task_id}/heartbeat",
            json={"worker_id": "worker-001"},
            headers={"X-Ingest-Secret": INGEST_SECRET},
        )
        
        assert resp.status_code == 200

    def test_task_endpoints_without_auth_fail(self, dual_auth_client) -> None:
        """Task endpoints reject requests without auth."""
        test_client, data_path = dual_auth_client
        
        # List tasks without auth
        resp = test_client.get("/ingest/tasks")
        assert resp.status_code == 401

    def test_task_endpoints_with_wrong_secret_fail(self, dual_auth_client) -> None:
        """Task endpoints reject wrong secret."""
        test_client, data_path = dual_auth_client
        
        resp = test_client.get(
            "/ingest/tasks",
            headers={"X-Ingest-Secret": "wrong-secret"},
        )
        assert resp.status_code == 401
