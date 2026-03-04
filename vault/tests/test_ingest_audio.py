"""Tests for POST /ingest/audio endpoint."""

from __future__ import annotations

import time
import pytest
from io import BytesIO
from pathlib import Path
from unittest.mock import AsyncMock, MagicMock, patch

import jwt
from fastapi.testclient import TestClient

from hemory_vault.ingest.api import create_app
from hemory_vault.shared.session_validator import SessionStatus, SessionValidationResult


@pytest.fixture
def client():
    """Create a test client with auth disabled."""
    with patch("hemory_vault.ingest.api.load_config") as mock_config:
        cfg = mock_config.return_value
        cfg.vault_data_path = Path("/tmp/vault_test_audio")
        cfg.storage_backend = "local"
        cfg.jwt_auth_enabled = False
        cfg.ingest_secret = None
        cfg.voiceprint_enabled = False
        cfg.summarize_enabled = False
        cfg.router_jwks_url = ""
        cfg.session_validate_enabled = False
        cfg.registration_enabled = False
        cfg.task_db_path = cfg.vault_data_path / ".tasks.db"
        cfg.max_concurrent_tasks_global = 100
        cfg.max_tasks_per_user = 10
        cfg.worker_heartbeat_timeout_s = 60
        cfg.task_assignment_timeout_s = 1200
        cfg.resource_profiles_order = ["cpu-only", "gpu-medium", "gpu-large"]
        cfg.jobs_db_path = cfg.vault_data_path / ".jobs.db"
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

        # Clean up test dir
        import shutil
        shutil.rmtree(cfg.vault_data_path, ignore_errors=True)
        cfg.vault_data_path.mkdir(parents=True, exist_ok=True)

        app = create_app()
        yield TestClient(app)

        shutil.rmtree(cfg.vault_data_path, ignore_errors=True)


BASE_NAME = "20260211_100000"
USER_ID = "test_user_hash"


class TestIngestAudio:
    def test_upload_audio_success(self, client):
        """Upload a valid audio file returns 201."""
        audio_data = b"\x00" * 1024  # fake audio bytes
        resp = client.post(
            "/ingest/audio",
            data={
                "user_id": USER_ID,
                "base_name": BASE_NAME,
                "segment_index": "0",
                "recorded_at": "2026-02-11T10:00:00Z",
                "duration_ms": "1800000",
                "source": "watch",
            },
            files={"file": ("20260211_100000.aac", BytesIO(audio_data), "audio/aac")},
        )
        assert resp.status_code == 201
        body = resp.json()
        assert body["base_name"] == BASE_NAME
        assert body["segment_index"] == 0
        assert body["status"] == "uploaded"
        assert "audio/2026/0211/" in body["path"]

    def test_upload_audio_idempotent(self, client):
        """Re-uploading same segment returns 201 with status 'replaced'."""
        audio_data = b"\x00" * 1024
        form = {
            "user_id": USER_ID,
            "base_name": BASE_NAME,
            "segment_index": "0",
            "recorded_at": "2026-02-11T10:00:00Z",
            "duration_ms": "1800000",
        }
        files = {"file": ("20260211_100000.aac", BytesIO(audio_data), "audio/aac")}

        # First upload
        resp1 = client.post("/ingest/audio", data=form, files=files)
        assert resp1.status_code == 201
        assert resp1.json()["status"] == "uploaded"

        # Second upload (idempotent)
        files2 = {"file": ("20260211_100000.aac", BytesIO(audio_data), "audio/aac")}
        resp2 = client.post("/ingest/audio", data=form, files=files2)
        assert resp2.status_code == 201
        assert resp2.json()["status"] == "replaced"

    def test_upload_empty_file_rejected(self, client):
        """Empty audio file returns 422."""
        resp = client.post(
            "/ingest/audio",
            data={
                "user_id": USER_ID,
                "base_name": BASE_NAME,
                "segment_index": "0",
                "recorded_at": "2026-02-11T10:00:00Z",
            },
            files={"file": ("empty.aac", BytesIO(b""), "audio/aac")},
        )
        assert resp.status_code == 422

    def test_upload_invalid_base_name(self, client):
        """Invalid base_name format returns 422."""
        resp = client.post(
            "/ingest/audio",
            data={
                "user_id": USER_ID,
                "base_name": "invalid_name",
                "segment_index": "0",
                "recorded_at": "2026-02-11T10:00:00Z",
            },
            files={"file": ("seg.aac", BytesIO(b"\x00" * 100), "audio/aac")},
        )
        assert resp.status_code == 422

    def test_upload_multiple_segments(self, client):
        """Upload multiple segments for same session."""
        for i in range(3):
            resp = client.post(
                "/ingest/audio",
                data={
                    "user_id": USER_ID,
                    "base_name": BASE_NAME,
                    "segment_index": str(i),
                    "recorded_at": "2026-02-11T10:00:00Z",
                    "duration_ms": "1800000",
                },
                files={"file": (f"seg_{i}.aac", BytesIO(b"\x00" * 512), "audio/aac")},
            )
            assert resp.status_code == 201
            assert resp.json()["segment_index"] == i

        # Verify paths: main=baseName.aac, sub=baseName_01.aac, baseName_02.aac
        # segment 0 -> 20260211_100000.aac
        # segment 1 -> 20260211_100000_01.aac
        # segment 2 -> 20260211_100000_02.aac

    def test_upload_negative_segment_index(self, client):
        """Negative segment_index should be rejected."""
        resp = client.post(
            "/ingest/audio",
            data={
                "user_id": USER_ID,
                "base_name": BASE_NAME,
                "segment_index": "-1",
                "recorded_at": "2026-02-11T10:00:00Z",
                "duration_ms": "1800000",
            },
            files={"file": ("test.aac", BytesIO(b"\x00" * 512), "audio/aac")},
        )
        assert resp.status_code == 422
        assert "segment_index" in resp.json()["detail"]

    def test_list_segments_with_nested_directories(self, client):
        """GET /ingest/audio/segments correctly enumerates files in YYYY/MMDD structure.

        Regression test: the scan must traverse {user_id}/audio/{YYYY}/{MMDD}/
        two-level directory layout, not the old single-level structure.
        """
        # Upload segments across different dates (different YYYY/MMDD dirs)
        test_cases = [
            ("20260211_100000", 0, "2026-02-11T10:00:00Z"),
            ("20260211_100000", 1, "2026-02-11T10:00:00Z"),
            ("20260212_150000", 0, "2026-02-12T15:00:00Z"),
            ("20260301_080000", 0, "2026-03-01T08:00:00Z"),
        ]

        for base_name, seg_idx, recorded_at in test_cases:
            resp = client.post(
                "/ingest/audio",
                data={
                    "user_id": USER_ID,
                    "base_name": base_name,
                    "segment_index": str(seg_idx),
                    "recorded_at": recorded_at,
                    "duration_ms": "1800000",
                },
                files={"file": (f"{base_name}_{seg_idx}.aac", BytesIO(b"\x00" * 512), "audio/aac")},
            )
            assert resp.status_code == 201

        # Find the auth dependency used by list_audio_segments and override it
        app = client.app
        auth_dep = None
        for route in app.routes:
            if hasattr(route, "path") and route.path == "/ingest/audio/segments":
                for dep in route.dependant.dependencies:
                    auth_dep = dep.call
                    break
                break

        assert auth_dep is not None, "Could not find auth dependency on /ingest/audio/segments"

        app.dependency_overrides[auth_dep] = lambda: USER_ID
        try:
            resp = client.get("/ingest/audio/segments")
            assert resp.status_code == 200
            body = resp.json()
            assert body["total"] == 4

            segments = {(s["base_name"], s["segment_index"]) for s in body["segments"]}
            expected = {
                ("20260211_100000", 0),
                ("20260211_100000", 1),
                ("20260212_150000", 0),
                ("20260301_080000", 0),
            }
            assert segments == expected
        finally:
            app.dependency_overrides.pop(auth_dep, None)

    def test_list_segments_legacy_yyyymm_layout(self, client):
        """GET /ingest/audio/segments also finds files in old audio/{YYYYMM}/ layout."""
        # Manually create old-layout files on disk
        vault_root = Path("/tmp/vault_test_audio")
        old_dir = vault_root / USER_ID / "audio" / "202601"
        old_dir.mkdir(parents=True, exist_ok=True)
        (old_dir / "20260129_143000.aac").write_bytes(b"\x00" * 256)
        (old_dir / "20260129_143000_01.aac").write_bytes(b"\x00" * 256)

        # Override auth
        app = client.app
        auth_dep = None
        for route in app.routes:
            if hasattr(route, "path") and route.path == "/ingest/audio/segments":
                for dep in route.dependant.dependencies:
                    auth_dep = dep.call
                    break
                break

        app.dependency_overrides[auth_dep] = lambda: USER_ID
        try:
            resp = client.get("/ingest/audio/segments")
            assert resp.status_code == 200
            body = resp.json()
            segments = {(s["base_name"], s["segment_index"]) for s in body["segments"]}
            assert ("20260129_143000", 0) in segments
            assert ("20260129_143000", 1) in segments
        finally:
            app.dependency_overrides.pop(auth_dep, None)

    def test_list_segments_mixed_old_and_new_layout(self, client):
        """GET /ingest/audio/segments returns files from both old and new layouts."""
        vault_root = Path("/tmp/vault_test_audio")

        # Create old-layout file
        old_dir = vault_root / USER_ID / "audio" / "202601"
        old_dir.mkdir(parents=True, exist_ok=True)
        (old_dir / "20260115_090000.aac").write_bytes(b"\x00" * 128)

        # Upload via API to create new-layout file
        resp = client.post(
            "/ingest/audio",
            data={
                "user_id": USER_ID,
                "base_name": "20260211_100000",
                "segment_index": "0",
                "recorded_at": "2026-02-11T10:00:00Z",
                "duration_ms": "1800000",
            },
            files={"file": ("20260211_100000.aac", BytesIO(b"\x00" * 512), "audio/aac")},
        )
        assert resp.status_code == 201

        # Override auth
        app = client.app
        auth_dep = None
        for route in app.routes:
            if hasattr(route, "path") and route.path == "/ingest/audio/segments":
                for dep in route.dependant.dependencies:
                    auth_dep = dep.call
                    break
                break

        app.dependency_overrides[auth_dep] = lambda: USER_ID
        try:
            resp = client.get("/ingest/audio/segments")
            assert resp.status_code == 200
            body = resp.json()
            assert body["total"] == 2

            segments = {(s["base_name"], s["segment_index"]) for s in body["segments"]}
            assert segments == {
                ("20260115_090000", 0),  # old layout
                ("20260211_100000", 0),  # new layout
            }
        finally:
            app.dependency_overrides.pop(auth_dep, None)
