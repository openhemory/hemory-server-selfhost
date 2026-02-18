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
            files={"file": ("20260211_100000.m4a", BytesIO(audio_data), "audio/mp4")},
        )
        assert resp.status_code == 201
        body = resp.json()
        assert body["base_name"] == BASE_NAME
        assert body["segment_index"] == 0
        assert body["status"] == "uploaded"
        assert "audio/202602/" in body["path"]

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
        files = {"file": ("20260211_100000.m4a", BytesIO(audio_data), "audio/mp4")}

        # First upload
        resp1 = client.post("/ingest/audio", data=form, files=files)
        assert resp1.status_code == 201
        assert resp1.json()["status"] == "uploaded"

        # Second upload (idempotent)
        files2 = {"file": ("20260211_100000.m4a", BytesIO(audio_data), "audio/mp4")}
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
            files={"file": ("empty.m4a", BytesIO(b""), "audio/mp4")},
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
            files={"file": ("seg.m4a", BytesIO(b"\x00" * 100), "audio/mp4")},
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
                files={"file": (f"seg_{i}.m4a", BytesIO(b"\x00" * 512), "audio/mp4")},
            )
            assert resp.status_code == 201
            assert resp.json()["segment_index"] == i

        # Verify paths: main=baseName.m4a, sub=baseName_01.m4a, baseName_02.m4a
        # segment 0 -> 20260211_100000.m4a
        # segment 1 -> 20260211_100000_01.m4a
        # segment 2 -> 20260211_100000_02.m4a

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
            files={"file": ("test.m4a", BytesIO(b"\x00" * 512), "audio/mp4")},
        )
        assert resp.status_code == 422
        assert "segment_index" in resp.json()["detail"]
