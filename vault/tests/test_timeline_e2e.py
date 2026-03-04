"""End-to-end tests for the timeline feature.

Tests the full flow through HTTP API:
  12.1 Audio upload → finalize → base timeline → transcription ingest → enhanced timeline
  12.2 Rebuild single day → verify timeline rebuilt correctly
  12.3 Rebuild all → verify all timelines rebuilt, orphan files cleaned
"""

from __future__ import annotations

import json
import pytest
from io import BytesIO
from pathlib import Path
from unittest.mock import patch

from fastapi.testclient import TestClient

from hemory_vault.core_data.filesystem import (
    init_user_space,
    read_timeline,
    write_audio_metadata,
    write_speakers,
    write_srt,
    create_conversation_dir,
)
from hemory_vault.ingest.api import create_app
from hemory_vault.shared.storage.local import LocalStorageBackend
from hemory_vault.timeline.generator import generate_base_timeline_segment, upsert_timeline_segment


USER_ID = "user_e2e_test"
BASE_NAME = "20260222_143000"
CONV_ID = "conv_20260222_143000"

SAMPLE_SRT = """1
00:00:00,000 --> 00:00:05,000
[spk_00] Hello, how are you?

2
00:00:06,000 --> 00:00:10,000
[spk_01] I'm fine, thanks.

3
00:00:12,000 --> 00:00:18,000
[spk_00] Great, let's get started.
"""

SAMPLE_SPEAKERS = {
    "spk_00": {"name": "Alice", "voiceprint_id": "vp_001"},
    "spk_01": {"name": None, "voiceprint_id": None},
}


def _make_audio_metadata(base_name: str, session_start: str) -> dict:
    return {
        "schemaVersion": 1,
        "sessionId": base_name,
        "sessionStartTime": session_start,
        "segments": [
            {"segmentIndex": 0, "status": "completed", "duration": 600, "fileName": f"{base_name}.aac", "fileSize": 1024},
        ],
        "processing": {
            "status": "uploading",
            "worker_id": None,
            "claimed_at": None,
            "last_heartbeat": None,
            "completed_at": None,
            "error": None,
        },
    }


@pytest.fixture
def client(tmp_path):
    """Create a test client with all auth/features disabled for e2e testing."""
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


class TestE2EUploadFinalizeTranscription:
    """12.1 Audio upload → finalize → base timeline → transcription ingest → enhanced timeline."""

    def test_full_flow(self, client) -> None:
        test_client, data_path = client
        backend = LocalStorageBackend(data_path)

        # --- Step 1: Prepare audio metadata (simulate upload) ---
        init_user_space(backend, USER_ID)
        write_audio_metadata(backend, USER_ID, BASE_NAME, _make_audio_metadata(BASE_NAME, "2026-02-22T14:30:00Z"))

        # Also write a dummy audio file so the directory structure exists
        audio_dir = data_path / USER_ID / "audio" / "2026" / "0222"
        audio_dir.mkdir(parents=True, exist_ok=True)
        (audio_dir / f"{BASE_NAME}.aac").write_bytes(b"\x00" * 1024)

        # --- Step 2: Finalize audio upload ---
        resp = test_client.post(f"/ingest/audio/{USER_ID}/{BASE_NAME}/finalize")
        assert resp.status_code == 200, f"Finalize failed: {resp.text}"
        assert "finalized" in resp.json()["message"].lower() or "finalize" in resp.json()["message"].lower()

        # --- Step 3: Verify base timeline was generated ---
        tl = read_timeline(backend, USER_ID, "2026-02-22")
        assert tl is not None, "Base timeline should be generated after finalize"
        assert tl["date"] == "2026-02-22"
        assert tl["version"] == 1
        assert len(tl["segments"]) == 1

        seg = tl["segments"][0]
        assert seg["base_name"] == BASE_NAME
        assert seg["status"] == "uploaded"
        assert seg["start_time"] == "2026-02-22T14:30:00Z"
        assert seg["duration_ms"] > 0
        assert seg["conv_id"] is None
        assert seg["effective_duration_ms"] is None
        assert seg["speakers"] is None

        # --- Step 4: Ingest transcription ---
        resp = test_client.post("/ingest/transcription", json={
            "user_id": USER_ID,
            "conv_id": CONV_ID,
            "srt_content": SAMPLE_SRT,
            "recorded_at": "2026-02-22T14:30:00Z",
            "duration_ms": 18000,
            "source": "watch",
            "language": "en",
            "audio_path": f"{USER_ID}/audio/2026/0222/{BASE_NAME}.aac",
        })
        assert resp.status_code == 201, f"Transcription ingest failed: {resp.text}"
        assert resp.json()["status"] == "ingested"

        # --- Step 5: Verify enhanced timeline ---
        # The processing chain runs in background_tasks which TestClient executes synchronously
        tl = read_timeline(backend, USER_ID, "2026-02-22")
        assert tl is not None, "Timeline should still exist after enhancement"
        assert tl["version"] == 2, "Version should be incremented after enhancement"
        assert len(tl["segments"]) == 1

        seg = tl["segments"][0]
        assert seg["base_name"] == BASE_NAME
        assert seg["status"] == "processed"
        assert seg["conv_id"] == CONV_ID
        assert seg["effective_duration_ms"] is not None
        assert seg["effective_duration_ms"] > 0
        assert seg["silence_ratio"] is not None
        assert seg["speaker_count"] == 2
        assert seg["speakers"] is not None
        assert len(seg["speakers"]) == 2

    def test_finalize_generates_timeline_without_blocking_on_failure(self, client) -> None:
        """Timeline generation failure should not block finalize."""
        test_client, data_path = client
        backend = LocalStorageBackend(data_path)
        init_user_space(backend, USER_ID)

        # Write metadata with missing sessionStartTime (will cause timeline generation to fail)
        meta = {
            "schemaVersion": 1,
            "sessionId": BASE_NAME,
            "segments": [
                {"segmentIndex": 0, "status": "completed", "duration": 600},
            ],
            "processing": {"status": "uploading"},
        }
        write_audio_metadata(backend, USER_ID, BASE_NAME, meta)

        # Finalize should succeed even though timeline generation fails
        resp = test_client.post(f"/ingest/audio/{USER_ID}/{BASE_NAME}/finalize")
        assert resp.status_code == 200

        # No timeline should be generated (missing sessionStartTime)
        tl = read_timeline(backend, USER_ID, "2026-02-22")
        assert tl is None

    def test_multiple_sessions_same_day(self, client) -> None:
        """Multiple audio sessions on the same day produce multiple segments."""
        test_client, data_path = client
        backend = LocalStorageBackend(data_path)
        init_user_space(backend, USER_ID)

        base1 = "20260222_100000"
        base2 = "20260222_160000"

        # Upload and finalize first session
        write_audio_metadata(backend, USER_ID, base1, _make_audio_metadata(base1, "2026-02-22T10:00:00Z"))
        resp = test_client.post(f"/ingest/audio/{USER_ID}/{base1}/finalize")
        assert resp.status_code == 200

        # Upload and finalize second session
        write_audio_metadata(backend, USER_ID, base2, _make_audio_metadata(base2, "2026-02-22T16:00:00Z"))
        resp = test_client.post(f"/ingest/audio/{USER_ID}/{base2}/finalize")
        assert resp.status_code == 200

        # Both segments should be in the same day's timeline, sorted by start_time
        tl = read_timeline(backend, USER_ID, "2026-02-22")
        assert tl is not None
        assert len(tl["segments"]) == 2
        assert tl["segments"][0]["base_name"] == base1
        assert tl["segments"][0]["start_time"] == "2026-02-22T10:00:00Z"
        assert tl["segments"][1]["base_name"] == base2
        assert tl["segments"][1]["start_time"] == "2026-02-22T16:00:00Z"


class TestE2ERebuildSingleDay:
    """12.2 Rebuild single day → verify timeline rebuilt correctly."""

    def test_rebuild_single_day_via_api(self, client) -> None:
        test_client, data_path = client
        backend = LocalStorageBackend(data_path)
        init_user_space(backend, USER_ID)

        # Setup: audio metadata + conversation data
        write_audio_metadata(backend, USER_ID, BASE_NAME, _make_audio_metadata(BASE_NAME, "2026-02-22T14:30:00Z"))
        create_conversation_dir(backend, USER_ID, CONV_ID)
        write_srt(backend, USER_ID, CONV_ID, SAMPLE_SRT)
        write_speakers(backend, USER_ID, CONV_ID, SAMPLE_SPEAKERS)

        # Create an initial base-only timeline (simulating pre-enhancement state)
        seg = generate_base_timeline_segment(backend, USER_ID, BASE_NAME)
        assert seg is not None
        upsert_timeline_segment(backend, USER_ID, "2026-02-22", seg)

        tl_before = read_timeline(backend, USER_ID, "2026-02-22")
        assert tl_before["segments"][0]["status"] == "uploaded"

        # Trigger rebuild via API
        resp = test_client.post("/timeline/rebuild", json={
            "user_id": USER_ID,
            "date": "2026-02-22",
        })
        assert resp.status_code == 202

        # Verify rebuilt timeline includes enhancement from SRT/speakers
        tl_after = read_timeline(backend, USER_ID, "2026-02-22")
        assert tl_after is not None
        assert len(tl_after["segments"]) == 1

        seg = tl_after["segments"][0]
        assert seg["base_name"] == BASE_NAME
        assert seg["status"] == "processed"
        assert seg["conv_id"] == CONV_ID
        assert seg["effective_duration_ms"] is not None
        assert seg["speaker_count"] == 2
        assert seg["speakers"] == ["Alice", "spk_01"]

    def test_rebuild_empty_day(self, client) -> None:
        """Rebuilding a day with no audio data produces no timeline."""
        test_client, data_path = client
        backend = LocalStorageBackend(data_path)
        init_user_space(backend, USER_ID)

        resp = test_client.post("/timeline/rebuild", json={
            "user_id": USER_ID,
            "date": "2026-01-01",
        })
        assert resp.status_code == 202

        tl = read_timeline(backend, USER_ID, "2026-01-01")
        assert tl is None

    def test_rebuild_replaces_stale_timeline(self, client) -> None:
        """Rebuild should replace an existing stale timeline with fresh data."""
        test_client, data_path = client
        backend = LocalStorageBackend(data_path)
        init_user_space(backend, USER_ID)

        write_audio_metadata(backend, USER_ID, BASE_NAME, _make_audio_metadata(BASE_NAME, "2026-02-22T14:30:00Z"))

        # Create initial timeline with version bumped up
        seg = generate_base_timeline_segment(backend, USER_ID, BASE_NAME)
        upsert_timeline_segment(backend, USER_ID, "2026-02-22", seg)
        upsert_timeline_segment(backend, USER_ID, "2026-02-22", seg)  # version=2
        tl = read_timeline(backend, USER_ID, "2026-02-22")
        assert tl["version"] == 2

        # Rebuild should create a fresh timeline (version=1)
        resp = test_client.post("/timeline/rebuild", json={
            "user_id": USER_ID,
            "date": "2026-02-22",
        })
        assert resp.status_code == 202

        tl = read_timeline(backend, USER_ID, "2026-02-22")
        assert tl["version"] == 1


class TestE2ERebuildAll:
    """12.3 Rebuild all → verify all timelines rebuilt, orphan files cleaned."""

    def test_rebuild_all_via_api(self, client) -> None:
        test_client, data_path = client
        backend = LocalStorageBackend(data_path)
        init_user_space(backend, USER_ID)

        # Setup: two dates with audio
        base1 = "20260222_143000"
        base2 = "20260223_100000"
        write_audio_metadata(backend, USER_ID, base1, _make_audio_metadata(base1, "2026-02-22T14:30:00Z"))
        write_audio_metadata(backend, USER_ID, base2, _make_audio_metadata(base2, "2026-02-23T10:00:00Z"))

        # Add conversation data for one of them
        conv_id1 = f"conv_{base1}"
        create_conversation_dir(backend, USER_ID, conv_id1)
        write_srt(backend, USER_ID, conv_id1, SAMPLE_SRT)
        write_speakers(backend, USER_ID, conv_id1, SAMPLE_SPEAKERS)

        # Trigger full rebuild
        resp = test_client.post("/timeline/rebuild", json={
            "user_id": USER_ID,
        })
        assert resp.status_code == 202
        assert "Full rebuild" in resp.json()["message"] or "rebuild" in resp.json()["message"].lower()

        # Verify both dates have timelines
        tl_22 = read_timeline(backend, USER_ID, "2026-02-22")
        assert tl_22 is not None
        assert len(tl_22["segments"]) == 1
        assert tl_22["segments"][0]["status"] == "processed"  # Has SRT data
        assert tl_22["segments"][0]["conv_id"] == conv_id1

        tl_23 = read_timeline(backend, USER_ID, "2026-02-23")
        assert tl_23 is not None
        assert len(tl_23["segments"]) == 1
        assert tl_23["segments"][0]["status"] == "uploaded"  # No SRT data

    def test_rebuild_all_cleans_orphans(self, client) -> None:
        test_client, data_path = client
        backend = LocalStorageBackend(data_path)
        init_user_space(backend, USER_ID)

        # Setup: one date with audio
        write_audio_metadata(backend, USER_ID, BASE_NAME, _make_audio_metadata(BASE_NAME, "2026-02-22T14:30:00Z"))

        # Create an orphaned timeline for a date with no audio
        orphan_seg = generate_base_timeline_segment(backend, USER_ID, BASE_NAME)
        assert orphan_seg is not None
        upsert_timeline_segment(backend, USER_ID, "2026-01-15", orphan_seg)
        assert read_timeline(backend, USER_ID, "2026-01-15") is not None

        # Trigger full rebuild
        resp = test_client.post("/timeline/rebuild", json={
            "user_id": USER_ID,
        })
        assert resp.status_code == 202

        # Orphaned timeline should be cleaned up
        assert read_timeline(backend, USER_ID, "2026-01-15") is None

        # Valid timeline should still exist
        assert read_timeline(backend, USER_ID, "2026-02-22") is not None

    def test_rebuild_all_with_no_audio(self, client) -> None:
        """Full rebuild for a user with no audio data should clean everything."""
        test_client, data_path = client
        backend = LocalStorageBackend(data_path)
        init_user_space(backend, USER_ID)

        # Create an orphaned timeline
        orphan_seg = generate_base_timeline_segment(backend, USER_ID, BASE_NAME)
        # generate_base_timeline_segment returns None if no metadata exists
        # So we manually create a timeline file
        from hemory_vault.core_data.filesystem import write_timeline_locked
        
        def _create_orphan(existing):
            return {
                "date": "2026-03-01",
                "version": 1,
                "updated_at": "2026-03-01T00:00:00Z",
                "segments": [],
            }
        
        write_timeline_locked(backend, USER_ID, "2026-03-01", _create_orphan)
        assert read_timeline(backend, USER_ID, "2026-03-01") is not None

        # Full rebuild
        resp = test_client.post("/timeline/rebuild", json={
            "user_id": USER_ID,
        })
        assert resp.status_code == 202

        # Orphan should be cleaned
        assert read_timeline(backend, USER_ID, "2026-03-01") is None

    def test_query_timeline_after_rebuild(self, client) -> None:
        """Verify timeline query API returns correct data after rebuild."""
        test_client, data_path = client
        backend = LocalStorageBackend(data_path)
        init_user_space(backend, USER_ID)

        # Setup audio data
        write_audio_metadata(backend, USER_ID, BASE_NAME, _make_audio_metadata(BASE_NAME, "2026-02-22T14:30:00Z"))

        # Rebuild
        resp = test_client.post("/timeline/rebuild", json={
            "user_id": USER_ID,
            "date": "2026-02-22",
        })
        assert resp.status_code == 202

        # Query via GET API
        resp = test_client.get(f"/timeline/2026-02-22?user_id={USER_ID}")
        assert resp.status_code == 200
        data = resp.json()
        assert data["date"] == "2026-02-22"
        assert len(data["segments"]) == 1
        assert data["segments"][0]["base_name"] == BASE_NAME

        # Verify ETag header
        assert "etag" in resp.headers
        etag = resp.headers["etag"]

        # Conditional request with matching ETag should return 304
        resp2 = test_client.get(
            f"/timeline/2026-02-22?user_id={USER_ID}",
            headers={"If-None-Match": etag},
        )
        assert resp2.status_code == 304

    def test_range_query_after_rebuild(self, client) -> None:
        """Verify range query returns rebuilt timelines."""
        test_client, data_path = client
        backend = LocalStorageBackend(data_path)
        init_user_space(backend, USER_ID)

        # Setup two dates
        base1 = "20260220_090000"
        base2 = "20260222_143000"
        write_audio_metadata(backend, USER_ID, base1, _make_audio_metadata(base1, "2026-02-20T09:00:00Z"))
        write_audio_metadata(backend, USER_ID, base2, _make_audio_metadata(base2, "2026-02-22T14:30:00Z"))

        # Rebuild both
        test_client.post("/timeline/rebuild", json={"user_id": USER_ID, "date": "2026-02-20"})
        test_client.post("/timeline/rebuild", json={"user_id": USER_ID, "date": "2026-02-22"})

        # Range query
        resp = test_client.get(
            f"/timeline/range?user_id={USER_ID}&start=2026-02-19&end=2026-02-23"
        )
        assert resp.status_code == 200
        data = resp.json()
        assert data["start"] == "2026-02-19"
        assert data["end"] == "2026-02-23"
        assert len(data["days"]) == 2

        dates = [d["date"] for d in data["days"]]
        assert "2026-02-20" in dates
        assert "2026-02-22" in dates
