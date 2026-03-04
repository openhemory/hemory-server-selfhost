"""Tests for timeline internal API and rebuild logic."""

from __future__ import annotations

import json
import pytest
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
from hemory_vault.timeline.rebuilder import rebuild_all_timelines, rebuild_day_timeline


@pytest.fixture
def backend(tmp_path: Path) -> LocalStorageBackend:
    return LocalStorageBackend(tmp_path)


@pytest.fixture
def client(tmp_path):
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

USER_ID = "test_user_timeline"
BASE_NAME = "20260222_143000"
CONV_ID = "conv_20260222_143000"

SAMPLE_SRT = """1
00:00:00,000 --> 00:00:05,000
[spk_00] Hello

2
00:00:06,000 --> 00:00:10,000
[spk_01] Hi there
"""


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


class TestRebuildDayTimeline:
    def test_rebuild_with_audio(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        write_audio_metadata(backend, USER_ID, BASE_NAME, _make_audio_metadata(BASE_NAME, "2026-02-22T14:30:00Z"))

        count = rebuild_day_timeline(backend, USER_ID, "2026-02-22")
        assert count == 1

        tl = read_timeline(backend, USER_ID, "2026-02-22")
        assert tl is not None
        assert len(tl["segments"]) == 1
        assert tl["segments"][0]["base_name"] == BASE_NAME
        assert tl["segments"][0]["status"] == "uploaded"

    def test_rebuild_with_srt_enhances(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        write_audio_metadata(backend, USER_ID, BASE_NAME, _make_audio_metadata(BASE_NAME, "2026-02-22T14:30:00Z"))
        create_conversation_dir(backend, USER_ID, CONV_ID)
        write_srt(backend, USER_ID, CONV_ID, SAMPLE_SRT)
        write_speakers(backend, USER_ID, CONV_ID, {
            "spk_00": {"name": "Alice", "voiceprint_id": None},
            "spk_01": {"name": None, "voiceprint_id": None},
        })

        count = rebuild_day_timeline(backend, USER_ID, "2026-02-22")
        assert count == 1

        tl = read_timeline(backend, USER_ID, "2026-02-22")
        seg = tl["segments"][0]
        assert seg["status"] == "processed"
        assert seg["conv_id"] == CONV_ID
        assert seg["speaker_count"] == 2
        assert seg["speakers"] == ["Alice", "spk_01"]

    def test_rebuild_empty_date(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        count = rebuild_day_timeline(backend, USER_ID, "2026-01-01")
        assert count == 0
        assert read_timeline(backend, USER_ID, "2026-01-01") is None

    def test_rebuild_replaces_existing(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        write_audio_metadata(backend, USER_ID, BASE_NAME, _make_audio_metadata(BASE_NAME, "2026-02-22T14:30:00Z"))

        # Create initial timeline
        seg = generate_base_timeline_segment(backend, USER_ID, BASE_NAME)
        upsert_timeline_segment(backend, USER_ID, "2026-02-22", seg)
        tl = read_timeline(backend, USER_ID, "2026-02-22")
        assert tl["version"] == 1

        # Rebuild should create fresh timeline
        rebuild_day_timeline(backend, USER_ID, "2026-02-22")
        tl = read_timeline(backend, USER_ID, "2026-02-22")
        assert tl["version"] == 1  # Fresh, not incremented


class TestRebuildAllTimelines:
    def test_rebuild_multiple_dates(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        write_audio_metadata(backend, USER_ID, "20260222_143000",
                             _make_audio_metadata("20260222_143000", "2026-02-22T14:30:00Z"))
        write_audio_metadata(backend, USER_ID, "20260223_100000",
                             _make_audio_metadata("20260223_100000", "2026-02-23T10:00:00Z"))

        results = rebuild_all_timelines(backend, USER_ID)
        assert len(results) == 2
        assert results["2026-02-22"] == 1
        assert results["2026-02-23"] == 1

    def test_cleans_orphaned_timelines(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        write_audio_metadata(backend, USER_ID, BASE_NAME,
                             _make_audio_metadata(BASE_NAME, "2026-02-22T14:30:00Z"))

        # Create an orphaned timeline for a date with no audio
        seg = generate_base_timeline_segment(backend, USER_ID, BASE_NAME)
        upsert_timeline_segment(backend, USER_ID, "2026-01-01", seg)
        assert read_timeline(backend, USER_ID, "2026-01-01") is not None

        # Full rebuild should clean up orphan
        rebuild_all_timelines(backend, USER_ID)
        assert read_timeline(backend, USER_ID, "2026-01-01") is None
        assert read_timeline(backend, USER_ID, "2026-02-22") is not None


class TestEnhanceEndpoint:
    def test_enhance_success(self, client) -> None:
        test_client, data_path = client
        backend = LocalStorageBackend(data_path)
        init_user_space(backend, USER_ID)
        write_audio_metadata(backend, USER_ID, BASE_NAME,
                             _make_audio_metadata(BASE_NAME, "2026-02-22T14:30:00Z"))
        seg = generate_base_timeline_segment(backend, USER_ID, BASE_NAME)
        upsert_timeline_segment(backend, USER_ID, "2026-02-22", seg)

        resp = test_client.post("/internal/timeline/enhance", json={
            "user_id": USER_ID,
            "base_name": BASE_NAME,
            "conv_id": CONV_ID,
            "effective_duration_ms": 1000000,
            "silence_ratio": 0.15,
            "speaker_count": 2,
            "speakers": ["Alice", "Bob"],
        })
        assert resp.status_code == 200
        assert "enhanced" in resp.json()["message"]

        tl = read_timeline(backend, USER_ID, "2026-02-22")
        assert tl["segments"][0]["status"] == "processed"

    def test_enhance_not_found(self, client) -> None:
        test_client, data_path = client
        backend = LocalStorageBackend(data_path)
        init_user_space(backend, USER_ID)

        resp = test_client.post("/internal/timeline/enhance", json={
            "user_id": USER_ID,
            "base_name": "20260222_999999",
            "conv_id": "conv_20260222_999999",
            "effective_duration_ms": 1000,
            "silence_ratio": 0.1,
            "speaker_count": 1,
            "speakers": ["Alice"],
        })
        assert resp.status_code == 404


class TestRebuildEndpoint:
    def test_rebuild_single_day(self, client) -> None:
        test_client, data_path = client
        resp = test_client.post("/timeline/rebuild", json={
            "user_id": USER_ID,
            "date": "2026-02-22",
        })
        assert resp.status_code == 202
        assert "2026-02-22" in resp.json()["message"]

    def test_rebuild_full(self, client) -> None:
        test_client, data_path = client
        resp = test_client.post("/timeline/rebuild", json={
            "user_id": USER_ID,
        })
        assert resp.status_code == 202
        assert "Full rebuild" in resp.json()["message"]

    def test_rebuild_invalid_date(self, client) -> None:
        test_client, data_path = client
        resp = test_client.post("/timeline/rebuild", json={
            "user_id": USER_ID,
            "date": "20260222",
        })
        assert resp.status_code == 422
