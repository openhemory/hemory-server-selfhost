"""Tests for timeline query API endpoints."""

from __future__ import annotations

import json
import pytest
from pathlib import Path
from unittest.mock import patch

from fastapi.testclient import TestClient

from hemory_vault.ingest.api import create_app
from hemory_vault.core_data.filesystem import init_user_space
from hemory_vault.shared.storage.local import LocalStorageBackend
from hemory_vault.timeline.generator import upsert_timeline_segment
from hemory_vault.timeline.models import SegmentStatus, TimelineSegment


@pytest.fixture
def client(tmp_path):
    """Create a test client with auth disabled."""
    with patch("hemory_vault.ingest.api.load_config") as mock_config:
        cfg = mock_config.return_value
        cfg.vault_data_path = tmp_path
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

        app = create_app()
        yield TestClient(app), tmp_path


USER_ID = "user_abc123"


def _setup_timeline(data_path: Path) -> None:
    """Create a sample timeline for testing."""
    backend = LocalStorageBackend(data_path)
    init_user_space(backend, USER_ID)
    seg = TimelineSegment(
        base_name="20260222_143000",
        start_time="14:30:00",
        end_time="15:00:00",
        duration_ms=1800000,
        segment_count=3,
    )
    upsert_timeline_segment(backend, USER_ID, "2026-02-22", seg)


class TestGetDailyTimeline:
    def test_get_existing_timeline(self, client) -> None:
        test_client, data_path = client
        _setup_timeline(data_path)

        resp = test_client.get(f"/timeline/2026-02-22?user_id={USER_ID}")
        assert resp.status_code == 200
        data = resp.json()
        assert data["date"] == "2026-02-22"
        assert data["version"] == 1
        assert len(data["segments"]) == 1
        assert data["segments"][0]["base_name"] == "20260222_143000"
        assert resp.headers.get("etag") == "1"

    def test_get_empty_date(self, client) -> None:
        test_client, data_path = client
        backend = LocalStorageBackend(data_path)
        init_user_space(backend, USER_ID)

        resp = test_client.get(f"/timeline/2026-01-01?user_id={USER_ID}")
        assert resp.status_code == 200
        data = resp.json()
        assert data["date"] == "2026-01-01"
        assert data["version"] == 0
        assert data["segments"] == []

    def test_conditional_request_304(self, client) -> None:
        test_client, data_path = client
        _setup_timeline(data_path)

        resp = test_client.get(
            f"/timeline/2026-02-22?user_id={USER_ID}",
            headers={"If-None-Match": "1"},
        )
        assert resp.status_code == 304

    def test_conditional_request_200_on_mismatch(self, client) -> None:
        test_client, data_path = client
        _setup_timeline(data_path)

        resp = test_client.get(
            f"/timeline/2026-02-22?user_id={USER_ID}",
            headers={"If-None-Match": "99"},
        )
        assert resp.status_code == 200

    def test_invalid_date_format(self, client) -> None:
        test_client, _ = client
        resp = test_client.get(f"/timeline/20260222?user_id={USER_ID}")
        assert resp.status_code == 422


class TestGetTimelineRange:
    def test_range_with_data(self, client) -> None:
        test_client, data_path = client
        _setup_timeline(data_path)

        resp = test_client.get(
            f"/timeline/range?start=2026-02-01&end=2026-02-28&user_id={USER_ID}"
        )
        assert resp.status_code == 200
        data = resp.json()
        assert data["start"] == "2026-02-01"
        assert data["end"] == "2026-02-28"
        assert len(data["days"]) == 1
        assert data["days"][0]["date"] == "2026-02-22"
        assert data["days"][0]["segment_count"] == 1
        assert data["days"][0]["total_duration_ms"] == 1800000

    def test_range_empty(self, client) -> None:
        test_client, data_path = client
        backend = LocalStorageBackend(data_path)
        init_user_space(backend, USER_ID)

        resp = test_client.get(
            f"/timeline/range?start=2026-01-01&end=2026-01-31&user_id={USER_ID}"
        )
        assert resp.status_code == 200
        data = resp.json()
        assert data["days"] == []

    def test_range_start_after_end(self, client) -> None:
        test_client, _ = client
        resp = test_client.get(
            f"/timeline/range?start=2026-03-01&end=2026-02-01&user_id={USER_ID}"
        )
        assert resp.status_code == 422

    def test_range_exceeds_365_days(self, client) -> None:
        test_client, _ = client
        resp = test_client.get(
            f"/timeline/range?start=2025-01-01&end=2026-12-31&user_id={USER_ID}"
        )
        assert resp.status_code == 422
