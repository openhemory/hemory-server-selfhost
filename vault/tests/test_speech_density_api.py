"""Integration tests for GET /timeline/{date}/speech-density endpoint."""

from __future__ import annotations

import json
from pathlib import Path
from unittest.mock import patch

import pytest
from fastapi.testclient import TestClient

from hemory_vault.ingest.api import create_app
from hemory_vault.core_data.filesystem import init_user_space
from hemory_vault.shared.storage.local import LocalStorageBackend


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


USER_ID = "user_density_test"


def _create_srt(data_path: Path, date_str: str = "2026-03-02", content: str | None = None):
    """Create SRT file and timeline JSON for testing."""
    backend = LocalStorageBackend(data_path)
    init_user_space(backend, USER_ID)

    year = date_str[:4]
    mmdd = date_str[5:7] + date_str[8:10]
    timeline_dir = data_path / USER_ID / "timeline" / year
    timeline_dir.mkdir(parents=True, exist_ok=True)

    if content is None:
        content = (
            "1\n"
            "00:00:01,000 --> 00:00:03,000\n"
            "你好世界\n"
            "\n"
            "2\n"
            "00:05:01,000 --> 00:05:04,000\n"
            "[spk_00] hello world\n"
        )

    (timeline_dir / f"{mmdd}.srt").write_text(content, encoding="utf-8")
    (timeline_dir / f"{mmdd}.json").write_text(json.dumps({
        "date": date_str,
        "version": 1,
        "updated_at": None,
        "segments": [],
        "srt_generated_at": "2026-03-02T10:00:00+00:00",
    }), encoding="utf-8")


class TestSpeechDensityAPI:
    def test_normal_computation(self, client):
        tc, data_path = client
        _create_srt(data_path)

        resp = tc.get(f"/timeline/2026-03-02/speech-density?user_id={USER_ID}")
        assert resp.status_code == 200

        body = resp.json()
        assert body["date"] == "2026-03-02"
        assert body["bucket_size_minutes"] == 5
        assert body["max_char_count"] == 4  # 你好世界
        assert len(body["buckets"]) == 2
        assert body["buckets"][0]["minute"] == 0
        assert body["buckets"][0]["density"] == 1.0
        assert body["buckets"][1]["minute"] == 5

    def test_no_srt_returns_404(self, client):
        tc, _ = client
        resp = tc.get(f"/timeline/2026-03-02/speech-density?user_id={USER_ID}")
        assert resp.status_code == 404

    def test_empty_srt_returns_404(self, client):
        tc, data_path = client
        _create_srt(data_path, content="  \n\n  ")

        resp = tc.get(f"/timeline/2026-03-02/speech-density?user_id={USER_ID}")
        assert resp.status_code == 404

    def test_cache_persisted(self, client):
        tc, data_path = client
        _create_srt(data_path)

        resp1 = tc.get(f"/timeline/2026-03-02/speech-density?user_id={USER_ID}")
        assert resp1.status_code == 200

        # Verify .density.json exists
        density_path = data_path / USER_ID / "timeline" / "2026" / "0302.density.json"
        assert density_path.exists()

        # Verify density_generated_at in timeline JSON
        timeline_path = data_path / USER_ID / "timeline" / "2026" / "0302.json"
        timeline = json.loads(timeline_path.read_text())
        assert "density_generated_at" in timeline

    def test_cache_hit(self, client):
        tc, data_path = client
        _create_srt(data_path)

        resp1 = tc.get(f"/timeline/2026-03-02/speech-density?user_id={USER_ID}")
        assert resp1.status_code == 200

        resp2 = tc.get(f"/timeline/2026-03-02/speech-density?user_id={USER_ID}")
        assert resp2.status_code == 200
        assert resp2.json() == resp1.json()

    def test_invalid_date_returns_422(self, client):
        tc, _ = client
        resp = tc.get(f"/timeline/bad-date/speech-density?user_id={USER_ID}")
        assert resp.status_code == 422
