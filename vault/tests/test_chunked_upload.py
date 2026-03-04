"""Tests for chunked audio upload endpoints."""

from __future__ import annotations

import io
import time
import zlib
import crc32c as _crc32c
from pathlib import Path
from unittest.mock import patch

import pytest
from fastapi.testclient import TestClient

from hemory_vault.ingest import api as ingest_api
from hemory_vault.ingest.api import create_app


@pytest.fixture
def client():
    """Create a test client with auth disabled."""
    with patch("hemory_vault.ingest.api.load_config") as mock_config:
        cfg = mock_config.return_value
        cfg.vault_data_path = Path("/tmp/vault_test_chunked")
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

        import shutil
        shutil.rmtree(cfg.vault_data_path, ignore_errors=True)
        cfg.vault_data_path.mkdir(parents=True, exist_ok=True)

        app = create_app()
        yield TestClient(app)

        shutil.rmtree(cfg.vault_data_path, ignore_errors=True)


def make_test_audio(size: int = 2048) -> bytes:
    return b"\x00\x01\x02\x03" * (size // 4)


def crc32_hex(data: bytes) -> str:
    return format(_crc32c.crc32c(data) & 0xFFFFFFFF, '08x')


USER_ID = "test_user_chunked"


class TestChunkedUpload:
    """Test chunked upload flow: init → chunks → complete."""

    def test_full_chunked_upload(self, client):
        """Test complete chunked upload flow."""
        audio_data = make_test_audio(2048)
        file_crc = crc32_hex(audio_data)

        # Step 1: Init
        init_resp = client.post("/ingest/audio/init", json={
            "user_id": USER_ID,
            "base_name": "20260217_120000",
            "segment_index": 0,
            "recorded_at": "2026-02-17T12:00:00Z",
            "duration_ms": 30000,
            "source": "watch",
            "total_size": len(audio_data),
            "file_crc32": file_crc,
        })
        assert init_resp.status_code == 201, init_resp.text
        init_data = init_resp.json()
        upload_id = init_data["upload_id"]
        chunk_size = init_data["chunk_size"]
        assert upload_id
        assert chunk_size > 0

        # Step 2: Upload chunks
        offset = 0
        chunk_index = 0
        while offset < len(audio_data):
            chunk_data = audio_data[offset:offset + chunk_size]
            chunk_crc = crc32_hex(chunk_data)

            resp = client.put(
                "/ingest/audio/chunk",
                data={
                    "upload_id": upload_id,
                    "chunk_index": str(chunk_index),
                    "chunk_crc32": chunk_crc,
                },
                files={"chunk": ("chunk", io.BytesIO(chunk_data), "application/octet-stream")},
            )
            assert resp.status_code == 200, resp.text
            assert resp.json()["status"] == "uploaded"

            offset += chunk_size
            chunk_index += 1

        # Step 3: Complete
        complete_resp = client.post("/ingest/audio/complete", json={
            "upload_id": upload_id,
            "file_crc32": file_crc,
        })
        assert complete_resp.status_code == 201, complete_resp.text
        result = complete_resp.json()
        assert result["status"] == "completed"
        assert result["base_name"] == "20260217_120000"
        assert result["segment_index"] == 0

    def test_chunk_crc32_mismatch(self, client):
        """Test that chunk with wrong CRC32 is rejected."""
        audio_data = make_test_audio(1024)
        file_crc = crc32_hex(audio_data)

        init_resp = client.post("/ingest/audio/init", json={
            "user_id": USER_ID,
            "base_name": "20260217_130000",
            "segment_index": 0,
            "recorded_at": "2026-02-17T13:00:00Z",
            "duration_ms": 10000,
            "source": "watch",
            "total_size": len(audio_data),
            "file_crc32": file_crc,
        })
        assert init_resp.status_code == 201
        upload_id = init_resp.json()["upload_id"]

        resp = client.put(
            "/ingest/audio/chunk",
            data={
                "upload_id": upload_id,
                "chunk_index": "0",
                "chunk_crc32": "deadbeef",
            },
            files={"chunk": ("chunk", io.BytesIO(audio_data), "application/octet-stream")},
        )
        assert resp.status_code == 422
        assert "CRC32 mismatch" in resp.text

    def test_complete_file_crc32_mismatch(self, client):
        """Test that complete with wrong file CRC32 is rejected."""
        audio_data = make_test_audio(1024)
        file_crc = crc32_hex(audio_data)

        init_resp = client.post("/ingest/audio/init", json={
            "user_id": USER_ID,
            "base_name": "20260217_140000",
            "segment_index": 0,
            "recorded_at": "2026-02-17T14:00:00Z",
            "duration_ms": 10000,
            "source": "watch",
            "total_size": len(audio_data),
            "file_crc32": file_crc,
        })
        assert init_resp.status_code == 201
        upload_id = init_resp.json()["upload_id"]
        chunk_size = init_resp.json()["chunk_size"]

        # Upload all chunks correctly
        offset = 0
        chunk_index = 0
        while offset < len(audio_data):
            chunk_data = audio_data[offset:offset + chunk_size]
            chunk_crc = crc32_hex(chunk_data)
            resp = client.put(
                "/ingest/audio/chunk",
                data={
                    "upload_id": upload_id,
                    "chunk_index": str(chunk_index),
                    "chunk_crc32": chunk_crc,
                },
                files={"chunk": ("chunk", io.BytesIO(chunk_data), "application/octet-stream")},
            )
            assert resp.status_code == 200
            offset += chunk_size
            chunk_index += 1

        # Complete with wrong file CRC32
        complete_resp = client.post("/ingest/audio/complete", json={
            "upload_id": upload_id,
            "file_crc32": "00000000",
        })
        assert complete_resp.status_code == 422
        assert "CRC32 mismatch" in complete_resp.text

    def test_invalid_upload_id(self, client):
        """Test that chunk upload with invalid upload_id is rejected."""
        resp = client.put(
            "/ingest/audio/chunk",
            data={
                "upload_id": "nonexistent-id",
                "chunk_index": "0",
                "chunk_crc32": crc32_hex(b"data"),
            },
            files={"chunk": ("chunk", io.BytesIO(b"data"), "application/octet-stream")},
        )
        assert resp.status_code == 404

    def test_complete_nonexistent_upload(self, client):
        """Test that complete with nonexistent upload_id is rejected."""
        resp = client.post("/ingest/audio/complete", json={
            "upload_id": "nonexistent-id",
            "file_crc32": "00000000",
        })
        assert resp.status_code == 404

    def test_multi_segment_chunked_upload(self, client):
        """Test chunked upload with multiple segments."""
        for seg_idx in range(3):
            audio_data = make_test_audio(1024 + seg_idx * 512)
            file_crc = crc32_hex(audio_data)

            init_resp = client.post("/ingest/audio/init", json={
                "user_id": USER_ID,
                "base_name": "20260217_150000",
                "segment_index": seg_idx,
                "recorded_at": "2026-02-17T15:00:00Z",
                "duration_ms": 10000,
                "source": "watch",
                "total_size": len(audio_data),
                "file_crc32": file_crc,
            })
            assert init_resp.status_code == 201
            upload_id = init_resp.json()["upload_id"]
            chunk_size = init_resp.json()["chunk_size"]

            offset = 0
            chunk_index = 0
            while offset < len(audio_data):
                chunk_data = audio_data[offset:offset + chunk_size]
                chunk_crc = crc32_hex(chunk_data)
                resp = client.put(
                    "/ingest/audio/chunk",
                    data={
                        "upload_id": upload_id,
                        "chunk_index": str(chunk_index),
                        "chunk_crc32": chunk_crc,
                    },
                    files={"chunk": ("chunk", io.BytesIO(chunk_data), "application/octet-stream")},
                )
                assert resp.status_code == 200
                offset += chunk_size
                chunk_index += 1

            complete_resp = client.post("/ingest/audio/complete", json={
                "upload_id": upload_id,
                "file_crc32": file_crc,
            })
            assert complete_resp.status_code == 201
            assert complete_resp.json()["segment_index"] == seg_idx

    def test_init_rejects_total_size_exceeding_limit(self, client):
        """Test that init rejects total_size > 50MB."""
        resp = client.post("/ingest/audio/init", json={
            "user_id": USER_ID,
            "base_name": "20260217_160000",
            "segment_index": 0,
            "recorded_at": "2026-02-17T16:00:00Z",
            "duration_ms": 10000,
            "source": "watch",
            "total_size": 51 * 1024 * 1024,  # 51MB > 50MB limit
            "file_crc32": "00000000",
        })
        assert resp.status_code == 422
        assert "too large" in resp.text.lower() or "exceeds" in resp.text.lower()

    def test_init_rejects_zero_total_size(self, client):
        """Test that init rejects total_size <= 0."""
        resp = client.post("/ingest/audio/init", json={
            "user_id": USER_ID,
            "base_name": "20260217_160100",
            "segment_index": 0,
            "recorded_at": "2026-02-17T16:01:00Z",
            "duration_ms": 10000,
            "source": "watch",
            "total_size": 0,
            "file_crc32": "00000000",
        })
        assert resp.status_code == 422

    def test_chunk_rejects_cumulative_size_exceeding_declared(self, client):
        """Test that uploading chunks exceeding declared total_size is rejected."""
        # Declare a small total_size but try to upload more data
        declared_size = 512
        audio_data = make_test_audio(declared_size)
        file_crc = crc32_hex(audio_data)

        init_resp = client.post("/ingest/audio/init", json={
            "user_id": USER_ID,
            "base_name": "20260217_170000",
            "segment_index": 0,
            "recorded_at": "2026-02-17T17:00:00Z",
            "duration_ms": 10000,
            "source": "watch",
            "total_size": declared_size,
            "file_crc32": file_crc,
        })
        assert init_resp.status_code == 201
        upload_id = init_resp.json()["upload_id"]

        # Upload first chunk matching declared size — should succeed
        chunk_crc = crc32_hex(audio_data)
        resp = client.put(
            "/ingest/audio/chunk",
            data={
                "upload_id": upload_id,
                "chunk_index": "0",
                "chunk_crc32": chunk_crc,
            },
            files={"chunk": ("chunk", io.BytesIO(audio_data), "application/octet-stream")},
        )
        assert resp.status_code == 200

        # Upload a second chunk — cumulative exceeds declared total_size
        extra_data = make_test_audio(512)
        extra_crc = crc32_hex(extra_data)
        resp2 = client.put(
            "/ingest/audio/chunk",
            data={
                "upload_id": upload_id,
                "chunk_index": "1",
                "chunk_crc32": extra_crc,
            },
            files={"chunk": ("chunk", io.BytesIO(extra_data), "application/octet-stream")},
        )
        assert resp2.status_code == 422
        assert "cumulative" in resp2.text.lower() or "exceeds" in resp2.text.lower()

    def test_chunk_retry_same_index_not_rejected(self, client):
        """Test that retrying the same chunk_index doesn't trigger cumulative size rejection."""
        audio_data = make_test_audio(2048)
        file_crc = crc32_hex(audio_data)

        init_resp = client.post("/ingest/audio/init", json={
            "user_id": USER_ID,
            "base_name": "20260217_180000",
            "segment_index": 0,
            "recorded_at": "2026-02-17T18:00:00Z",
            "duration_ms": 30000,
            "source": "watch",
            "total_size": len(audio_data),
            "file_crc32": file_crc,
        })
        assert init_resp.status_code == 201
        upload_id = init_resp.json()["upload_id"]
        chunk_size = init_resp.json()["chunk_size"]

        # Upload all chunks
        offset = 0
        chunk_index = 0
        while offset < len(audio_data):
            chunk_data = audio_data[offset:offset + chunk_size]
            chunk_crc = crc32_hex(chunk_data)
            resp = client.put(
                "/ingest/audio/chunk",
                data={
                    "upload_id": upload_id,
                    "chunk_index": str(chunk_index),
                    "chunk_crc32": chunk_crc,
                },
                files={"chunk": ("chunk", io.BytesIO(chunk_data), "application/octet-stream")},
            )
            assert resp.status_code == 200
            offset += chunk_size
            chunk_index += 1

        # Retry the last chunk — should succeed, not 422
        last_index = chunk_index - 1
        last_offset = last_index * chunk_size
        last_chunk = audio_data[last_offset:last_offset + chunk_size]
        last_crc = crc32_hex(last_chunk)
        retry_resp = client.put(
            "/ingest/audio/chunk",
            data={
                "upload_id": upload_id,
                "chunk_index": str(last_index),
                "chunk_crc32": last_crc,
            },
            files={"chunk": ("chunk", io.BytesIO(last_chunk), "application/octet-stream")},
        )
        assert retry_resp.status_code == 200, f"Chunk retry rejected: {retry_resp.text}"


class TestChunkedUploadTTLAndLimits:
    """Test TTL reaping, concurrent upload limits, and chunk size limits."""

    def test_expired_upload_session_reaped_on_init(self, client):
        """过期的上传会话在下次 init 时被自动清理。"""
        audio_data = make_test_audio(1024)
        file_crc = crc32_hex(audio_data)

        # Init a session
        init_resp = client.post("/ingest/audio/init", json={
            "user_id": USER_ID,
            "base_name": "20260217_200000",
            "segment_index": 0,
            "recorded_at": "2026-02-17T20:00:00Z",
            "duration_ms": 10000,
            "source": "watch",
            "total_size": len(audio_data),
            "file_crc32": file_crc,
        })
        assert init_resp.status_code == 201
        upload_id = init_resp.json()["upload_id"]

        # Manually expire the session by backdating created_at_mono
        # Access active_uploads through the app's closure
        # We need to find it — it's in the app's scope
        from hemory_vault.ingest.api import create_app
        # The active_uploads dict is captured in the closure; we can access it
        # via the upload_chunk endpoint by checking the session exists
        # Instead, let's just verify the session is not found after TTL
        # by patching time.monotonic

        # Simulate: set created_at_mono to far in the past
        # We'll use the fact that upload_chunk checks for the session
        # First verify it exists
        chunk_crc = crc32_hex(audio_data)
        resp = client.put(
            "/ingest/audio/chunk",
            data={"upload_id": upload_id, "chunk_index": "0", "chunk_crc32": chunk_crc},
            files={"chunk": ("chunk", io.BytesIO(audio_data), "application/octet-stream")},
        )
        assert resp.status_code == 200

        # Now patch UPLOAD_SESSION_TTL to 0 so everything is expired
        with patch.object(ingest_api, 'UPLOAD_SESSION_TTL', 0):
            # Init a new session — should trigger reaping of the old one
            init_resp2 = client.post("/ingest/audio/init", json={
                "user_id": USER_ID,
                "base_name": "20260217_200100",
                "segment_index": 0,
                "recorded_at": "2026-02-17T20:01:00Z",
                "duration_ms": 10000,
                "source": "watch",
                "total_size": len(audio_data),
                "file_crc32": file_crc,
            })
            assert init_resp2.status_code == 201

        # The old upload_id should now be gone (reaped)
        resp2 = client.put(
            "/ingest/audio/chunk",
            data={"upload_id": upload_id, "chunk_index": "0", "chunk_crc32": chunk_crc},
            files={"chunk": ("chunk", io.BytesIO(audio_data), "application/octet-stream")},
        )
        assert resp2.status_code == 404

    def test_concurrent_upload_limit(self, client):
        """超过并发上传上限时返回 503。"""
        audio_data = make_test_audio(512)
        file_crc = crc32_hex(audio_data)

        # Temporarily lower the limit
        with patch.object(ingest_api, 'MAX_CONCURRENT_UPLOADS', 2):
            # Create 2 sessions (at limit)
            for i in range(2):
                resp = client.post("/ingest/audio/init", json={
                    "user_id": USER_ID,
                    "base_name": f"20260217_21000{i}",
                    "segment_index": 0,
                    "recorded_at": "2026-02-17T21:00:00Z",
                    "duration_ms": 10000,
                    "source": "watch",
                    "total_size": len(audio_data),
                    "file_crc32": file_crc,
                })
                assert resp.status_code == 201, f"Session {i} failed: {resp.text}"

            # 3rd session should be rejected
            resp = client.post("/ingest/audio/init", json={
                "user_id": USER_ID,
                "base_name": "20260217_210002",
                "segment_index": 0,
                "recorded_at": "2026-02-17T21:00:00Z",
                "duration_ms": 10000,
                "source": "watch",
                "total_size": len(audio_data),
                "file_crc32": file_crc,
            })
            assert resp.status_code == 503
            assert "concurrent" in resp.text.lower() or "Too many" in resp.text

    def test_oversized_chunk_rejected_with_413(self, client):
        """单个 chunk 超过大小限制时返回 413。

        per_chunk_limit = max(declared_chunk_size, MAX_CHUNK_SIZE) + 1024
        declared_chunk_size = 512KB (from init), MAX_CHUNK_SIZE = 2MB (default)
        → limit = 2MB + 1KB ≈ 2098176 bytes

        为了不分配过大内存，将 MAX_CHUNK_SIZE patch 为 256，
        使 limit = max(512KB, 256) + 1024 = 525312 bytes，
        然后发送 600KB chunk 触发 413。
        """
        big_total = 1 * 1024 * 1024  # 1MB total — 不触发 cumulative 422
        audio_data = make_test_audio(big_total)
        file_crc = crc32_hex(audio_data)

        # patch MAX_CHUNK_SIZE 使 per_chunk_limit 可控
        with patch.object(ingest_api, 'MAX_CHUNK_SIZE', 256):
            init_resp = client.post("/ingest/audio/init", json={
                "user_id": USER_ID,
                "base_name": "20260217_220000",
                "segment_index": 0,
                "recorded_at": "2026-02-17T22:00:00Z",
                "duration_ms": 10000,
                "source": "watch",
                "total_size": big_total,
                "file_crc32": file_crc,
            })
            assert init_resp.status_code == 201
            upload_id = init_resp.json()["upload_id"]

            # 600KB > 525312 bytes limit → 413
            big_chunk = b"\x00" * (600 * 1024)
            chunk_crc = crc32_hex(big_chunk)
            resp = client.put(
                "/ingest/audio/chunk",
                data={"upload_id": upload_id, "chunk_index": "0", "chunk_crc32": chunk_crc},
                files={"chunk": ("chunk", io.BytesIO(big_chunk), "application/octet-stream")},
            )
            assert resp.status_code == 413
            assert "too large" in resp.text.lower() or "limit" in resp.text.lower()
