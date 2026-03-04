"""Tests for timeline API authentication scenarios."""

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
from hemory_vault.timeline.generator import generate_base_timeline_segment, upsert_timeline_segment


USER_ID = "user_abc123"
BASE_NAME = "20260222_143000"
CONV_ID = "conv_20260222_143000"
INGEST_SECRET = "test-secret-123"


def _make_audio_metadata(base_name: str, session_start: str) -> dict:
    return {
        "schemaVersion": 1,
        "sessionId": base_name,
        "sessionStartTime": session_start,
        "segments": [
            {"segmentIndex": 0, "status": "completed", "duration": 600},
            {"segmentIndex": 1, "status": "completed", "duration": 600},
        ],
        "processing": {"status": "completed"},
    }


@pytest.fixture
def jwt_enabled_client(tmp_path):
    """Client with JWT auth enabled (default production config)."""
    with patch("hemory_vault.ingest.api.load_config") as mock_config:
        cfg = mock_config.return_value
        cfg.vault_data_path = tmp_path
        cfg.storage_backend = "local"
        cfg.jwt_auth_enabled = True  # JWT enabled
        cfg.ingest_secret = INGEST_SECRET  # Shared secret for internal endpoints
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


@pytest.fixture
def jwt_no_secret_client(tmp_path):
    """Client with JWT auth enabled but NO ingest_secret (misconfigured)."""
    with patch("hemory_vault.ingest.api.load_config") as mock_config:
        cfg = mock_config.return_value
        cfg.vault_data_path = tmp_path
        cfg.storage_backend = "local"
        cfg.jwt_auth_enabled = True
        cfg.ingest_secret = None  # Missing!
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


class TestFailCloseWithoutIngestSecret:
    """When jwt_auth_enabled=true and ingest_secret=None, internal/task endpoints must reject."""

    def test_internal_enhance_rejects_without_secret(self, jwt_no_secret_client) -> None:
        """Internal endpoint rejects all requests when ingest_secret is not configured."""
        test_client, _ = jwt_no_secret_client
        resp = test_client.post(
            "/internal/timeline/enhance",
            json={
                "user_id": USER_ID,
                "base_name": BASE_NAME,
                "conv_id": CONV_ID,
                "effective_duration_ms": 1000000,
                "silence_ratio": 0.15,
                "speaker_count": 2,
                "speakers": ["Alice", "Bob"],
            },
        )
        assert resp.status_code == 401

    def test_internal_enhance_rejects_random_secret(self, jwt_no_secret_client) -> None:
        """Internal endpoint rejects even if caller sends an X-Ingest-Secret."""
        test_client, _ = jwt_no_secret_client
        resp = test_client.post(
            "/internal/timeline/enhance",
            json={
                "user_id": USER_ID,
                "base_name": BASE_NAME,
                "conv_id": CONV_ID,
                "effective_duration_ms": 1000000,
                "silence_ratio": 0.15,
                "speaker_count": 2,
                "speakers": ["Alice", "Bob"],
            },
            headers={"X-Ingest-Secret": "some-random-value"},
        )
        assert resp.status_code == 401

    def test_task_list_rejects_without_auth(self, jwt_no_secret_client) -> None:
        """Task endpoint rejects unauthenticated requests."""
        test_client, _ = jwt_no_secret_client
        resp = test_client.get("/ingest/tasks")
        assert resp.status_code == 401

    def test_task_list_rejects_random_secret(self, jwt_no_secret_client) -> None:
        """Task endpoint rejects X-Ingest-Secret when ingest_secret is not configured."""
        test_client, _ = jwt_no_secret_client
        resp = test_client.get(
            "/ingest/tasks",
            headers={"X-Ingest-Secret": "some-random-value"},
        )
        assert resp.status_code == 401


class TestInternalEndpointWithJWTEnabled:
    """Test that internal endpoints work with X-Ingest-Secret when JWT is enabled."""

    def test_enhance_with_ingest_secret(self, jwt_enabled_client) -> None:
        """Worker can call /internal/timeline/enhance with X-Ingest-Secret."""
        test_client, data_path = jwt_enabled_client
        backend = LocalStorageBackend(data_path)
        
        # Setup: create timeline segment
        init_user_space(backend, USER_ID)
        write_audio_metadata(
            backend, USER_ID, BASE_NAME,
            _make_audio_metadata(BASE_NAME, "2026-02-22T14:30:00Z")
        )
        seg = generate_base_timeline_segment(backend, USER_ID, BASE_NAME)
        upsert_timeline_segment(backend, USER_ID, "2026-02-22", seg)

        # Worker calls enhance with X-Ingest-Secret header
        resp = test_client.post(
            "/internal/timeline/enhance",
            json={
                "user_id": USER_ID,
                "base_name": BASE_NAME,
                "conv_id": CONV_ID,
                "effective_duration_ms": 1000000,
                "silence_ratio": 0.15,
                "speaker_count": 2,
                "speakers": ["Alice", "Bob"],
            },
            headers={"X-Ingest-Secret": INGEST_SECRET},
        )
        
        # Should succeed
        assert resp.status_code == 200
        assert "enhanced" in resp.json()["message"]

    def test_enhance_without_secret_fails(self, jwt_enabled_client) -> None:
        """Calling /internal/timeline/enhance without X-Ingest-Secret fails."""
        test_client, data_path = jwt_enabled_client
        backend = LocalStorageBackend(data_path)
        
        init_user_space(backend, USER_ID)
        write_audio_metadata(
            backend, USER_ID, BASE_NAME,
            _make_audio_metadata(BASE_NAME, "2026-02-22T14:30:00Z")
        )
        seg = generate_base_timeline_segment(backend, USER_ID, BASE_NAME)
        upsert_timeline_segment(backend, USER_ID, "2026-02-22", seg)

        # Call without auth header
        resp = test_client.post(
            "/internal/timeline/enhance",
            json={
                "user_id": USER_ID,
                "base_name": BASE_NAME,
                "conv_id": CONV_ID,
                "effective_duration_ms": 1000000,
                "silence_ratio": 0.15,
                "speaker_count": 2,
                "speakers": ["Alice", "Bob"],
            },
        )
        
        # Should fail with 401
        assert resp.status_code == 401

    def test_enhance_with_wrong_secret_fails(self, jwt_enabled_client) -> None:
        """Calling /internal/timeline/enhance with wrong secret fails."""
        test_client, data_path = jwt_enabled_client
        backend = LocalStorageBackend(data_path)
        
        init_user_space(backend, USER_ID)
        write_audio_metadata(
            backend, USER_ID, BASE_NAME,
            _make_audio_metadata(BASE_NAME, "2026-02-22T14:30:00Z")
        )
        seg = generate_base_timeline_segment(backend, USER_ID, BASE_NAME)
        upsert_timeline_segment(backend, USER_ID, "2026-02-22", seg)

        # Call with wrong secret
        resp = test_client.post(
            "/internal/timeline/enhance",
            json={
                "user_id": USER_ID,
                "base_name": BASE_NAME,
                "conv_id": CONV_ID,
                "effective_duration_ms": 1000000,
                "silence_ratio": 0.15,
                "speaker_count": 2,
                "speakers": ["Alice", "Bob"],
            },
            headers={"X-Ingest-Secret": "wrong-secret"},
        )
        
        # Should fail with 401
        assert resp.status_code == 401
