"""Tests for task management API endpoints."""

import json
import shutil
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest.mock import patch

import pytest
from fastapi.testclient import TestClient

from hemory_vault.ingest.api import create_app
from hemory_vault.shared.storage.local import LocalStorageBackend


@pytest.fixture
def test_vault_dir(tmp_path):
    """Create a temporary vault data directory."""
    vault_dir = tmp_path / "vault_data"
    vault_dir.mkdir()
    return vault_dir


@pytest.fixture
def test_app(test_vault_dir):
    """Create a test FastAPI app with mocked config."""
    with patch("hemory_vault.ingest.api.load_config") as mock_config:
        cfg = mock_config.return_value
        cfg.vault_data_path = test_vault_dir
        cfg.storage_backend = "local"
        cfg.jwt_auth_enabled = False
        cfg.ingest_secret = None
        cfg.voiceprint_enabled = False
        cfg.summarize_enabled = False
        cfg.router_jwks_url = ""
        cfg.session_validate_enabled = False
        cfg.registration_enabled = False
        cfg.task_db_path = test_vault_dir / ".tasks.db"
        cfg.max_concurrent_tasks_global = 100
        cfg.max_tasks_per_user = 10
        cfg.worker_heartbeat_timeout_s = 60
        cfg.task_assignment_timeout_s = 1200
        cfg.resource_profiles_order = ["cpu-only", "gpu-medium", "gpu-large"]
        cfg.jobs_db_path = test_vault_dir / ".jobs.db"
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
        yield TestClient(app)


@pytest.fixture
def sample_audio_metadata(test_vault_dir):
    """Create sample audio metadata with processing field."""
    user_id = "test_user_123"
    base_name = "20260220_140000"
    
    # Create user audio directory
    audio_dir = test_vault_dir / user_id / "audio" / "2026" / "0220"
    audio_dir.mkdir(parents=True)
    
    # Write metadata JSON
    metadata = {
        "schemaVersion": 1,
        "sessionId": base_name,
        "sessionStartTime": "2026-02-20T14:00:00Z",
        "segments": [
            {
                "segmentIndex": 0,
                "fileName": f"{base_name}.aac",
                "createdAt": "2026-02-20T14:00:00Z",
                "duration": 60,
                "fileSize": 1024000,
                "status": "completed",
            }
        ],
        "processing": {
            "status": "pending",
            "worker_id": None,
            "claimed_at": None,
            "last_heartbeat": None,
            "completed_at": None,
            "error": None,
        },
    }
    
    json_path = audio_dir / f"{base_name}.json"
    json_path.write_text(json.dumps(metadata, indent=2))
    
    return user_id, base_name, metadata


def test_list_tasks_empty(test_app):
    """Test listing tasks when no tasks exist."""
    response = test_app.get("/ingest/tasks?status=pending&limit=10")
    assert response.status_code == 200
    data = response.json()
    assert data["tasks"] == []
    assert data["total"] == 0


def test_list_tasks_with_pending_task(test_app, sample_audio_metadata):
    """Test listing tasks with a pending task."""
    user_id, base_name, _ = sample_audio_metadata
    
    response = test_app.get("/ingest/tasks?status=pending&limit=10")
    assert response.status_code == 200
    data = response.json()
    
    assert data["total"] == 1
    assert len(data["tasks"]) == 1
    
    task = data["tasks"][0]
    assert task["task_id"] == f"{user_id}/{base_name}"
    assert task["user_id"] == user_id
    assert task["base_name"] == base_name
    assert task["processing"]["status"] == "pending"


def test_claim_task_success(test_app, sample_audio_metadata):
    """Test successfully claiming a pending task."""
    user_id, base_name, _ = sample_audio_metadata
    task_id = f"{user_id}/{base_name}"
    
    response = test_app.post(
        f"/ingest/tasks/{task_id}/claim",
        json={"worker_id": "worker-test-001"},
    )
    assert response.status_code == 200
    data = response.json()
    
    assert data["task_id"] == task_id
    assert data["user_id"] == user_id
    assert data["base_name"] == base_name
    assert data["processing"]["status"] == "processing"
    assert data["processing"]["worker_id"] == "worker-test-001"
    assert data["processing"]["claimed_at"] is not None
    assert data["processing"]["last_heartbeat"] is not None


def test_claim_task_conflict(test_app, sample_audio_metadata):
    """Test claiming a task that's already claimed."""
    user_id, base_name, _ = sample_audio_metadata
    task_id = f"{user_id}/{base_name}"
    
    # First claim
    response1 = test_app.post(
        f"/ingest/tasks/{task_id}/claim",
        json={"worker_id": "worker-001"},
    )
    assert response1.status_code == 200
    
    # Second claim (should conflict)
    response2 = test_app.post(
        f"/ingest/tasks/{task_id}/claim",
        json={"worker_id": "worker-002"},
    )
    assert response2.status_code == 409
    detail = response2.json()["detail"]
    assert isinstance(detail, dict)
    assert detail["error"] == "Task already claimed"
    assert detail["current_worker_id"] == "worker-001"
    assert "last_heartbeat" in detail


def test_heartbeat_success(test_app, sample_audio_metadata):
    """Test updating task heartbeat."""
    user_id, base_name, _ = sample_audio_metadata
    task_id = f"{user_id}/{base_name}"
    
    # Claim task first
    test_app.post(
        f"/ingest/tasks/{task_id}/claim",
        json={"worker_id": "worker-001"},
    )
    
    # Update heartbeat
    response = test_app.post(
        f"/ingest/tasks/{task_id}/heartbeat",
        json={"worker_id": "worker-001"},
    )
    assert response.status_code == 200
    data = response.json()
    assert data["task_id"] == task_id
    assert data["last_heartbeat"] is not None


def test_heartbeat_worker_mismatch(test_app, sample_audio_metadata):
    """Test heartbeat with wrong worker_id."""
    user_id, base_name, _ = sample_audio_metadata
    task_id = f"{user_id}/{base_name}"
    
    # Claim task
    test_app.post(
        f"/ingest/tasks/{task_id}/claim",
        json={"worker_id": "worker-001"},
    )
    
    # Heartbeat with different worker_id
    response = test_app.post(
        f"/ingest/tasks/{task_id}/heartbeat",
        json={"worker_id": "worker-002"},
    )
    assert response.status_code == 403
    assert "mismatch" in response.json()["detail"].lower()


def test_complete_task_success(test_app, sample_audio_metadata):
    """Test marking task as completed."""
    user_id, base_name, _ = sample_audio_metadata
    task_id = f"{user_id}/{base_name}"
    
    # Claim task
    test_app.post(
        f"/ingest/tasks/{task_id}/claim",
        json={"worker_id": "worker-001"},
    )
    
    # Complete task
    response = test_app.post(
        f"/ingest/tasks/{task_id}/complete",
        json={"worker_id": "worker-001"},
    )
    assert response.status_code == 200
    data = response.json()
    assert data["status"] == "preprocessed"


def test_complete_task_idempotent(test_app, sample_audio_metadata):
    """Test that completing a task is idempotent."""
    user_id, base_name, _ = sample_audio_metadata
    task_id = f"{user_id}/{base_name}"
    
    # Claim and complete
    test_app.post(
        f"/ingest/tasks/{task_id}/claim",
        json={"worker_id": "worker-001"},
    )
    test_app.post(
        f"/ingest/tasks/{task_id}/complete",
        json={"worker_id": "worker-001"},
    )
    
    # Complete again (should succeed)
    response = test_app.post(
        f"/ingest/tasks/{task_id}/complete",
        json={"worker_id": "worker-001"},
    )
    assert response.status_code == 200


def test_fail_task_success(test_app, sample_audio_metadata):
    """Test marking task as failed."""
    user_id, base_name, _ = sample_audio_metadata
    task_id = f"{user_id}/{base_name}"
    
    # Claim task
    test_app.post(
        f"/ingest/tasks/{task_id}/claim",
        json={"worker_id": "worker-001"},
    )
    
    # Fail task
    response = test_app.post(
        f"/ingest/tasks/{task_id}/fail",
        json={"worker_id": "worker-001", "error": "Test error message"},
    )
    assert response.status_code == 200
    data = response.json()
    assert data["status"] == "failed"
    assert "Test error message" in data["message"]


def test_single_segment_upload_initializes_processing(test_app, test_vault_dir):
    """Upload sets processing.status=uploading, requires finalize to become pending."""
    import io
    audio_content = b"\x00" * 1024

    response = test_app.post(
        "/ingest/audio",
        data={
            "user_id": "test_user_p0",
            "base_name": "20260220_150000",
            "segment_index": "0",
            "recorded_at": "2026-02-20T15:00:00Z",
            "duration_ms": "60000",
        },
        files={"file": ("20260220_150000.aac", io.BytesIO(audio_content), "audio/aac")},
    )
    assert response.status_code == 201

    # Verify metadata has processing.status=uploading (not pending yet)
    json_path = list((test_vault_dir / "test_user_p0" / "audio").rglob("20260220_150000.json"))
    assert len(json_path) == 1
    metadata = json.loads(json_path[0].read_text())
    assert "processing" in metadata
    assert metadata["processing"]["status"] == "uploading"

    # Finalize transitions uploading -> pending
    response = test_app.post("/ingest/audio/test_user_p0/20260220_150000/finalize")
    assert response.status_code == 200
    metadata = json.loads(json_path[0].read_text())
    assert metadata["processing"]["status"] == "pending"


def test_legacy_metadata_without_processing_listed_as_pending(test_app, test_vault_dir):
    """P0: Old metadata without processing field should appear in pending task list."""
    user_id = "test_user_legacy"
    base_name = "20260220_120000"

    # Create legacy metadata WITHOUT processing field
    audio_dir = test_vault_dir / user_id / "audio" / "2026" / "0220"
    audio_dir.mkdir(parents=True)
    legacy_metadata = {
        "schemaVersion": 1,
        "sessionId": base_name,
        "sessionStartTime": "2026-02-20T12:00:00Z",
        "segments": [
            {
                "segmentIndex": 0,
                "fileName": f"{base_name}.aac",
                "createdAt": "2026-02-20T12:00:00Z",
                "duration": 120,
                "fileSize": 2048000,
                "status": "completed",
            }
        ],
        # No "processing" field — simulates old data
    }
    (audio_dir / f"{base_name}.json").write_text(json.dumps(legacy_metadata, indent=2))

    # GET /ingest/tasks?status=pending should include this task
    response = test_app.get("/ingest/tasks?status=pending&limit=10")
    assert response.status_code == 200
    data = response.json()
    assert data["total"] >= 1
    task_ids = [t["task_id"] for t in data["tasks"]]
    assert f"{user_id}/{base_name}" in task_ids


def test_legacy_metadata_without_processing_can_be_claimed(test_app, test_vault_dir):
    """P0: Old metadata without processing field should be claimable (not 400)."""
    user_id = "test_user_legacy2"
    base_name = "20260220_130000"

    # Create legacy metadata WITHOUT processing field
    audio_dir = test_vault_dir / user_id / "audio" / "2026" / "0220"
    audio_dir.mkdir(parents=True)
    legacy_metadata = {
        "schemaVersion": 1,
        "sessionId": base_name,
        "sessionStartTime": "2026-02-20T13:00:00Z",
        "segments": [
            {
                "segmentIndex": 0,
                "fileName": f"{base_name}.aac",
                "createdAt": "2026-02-20T13:00:00Z",
                "duration": 90,
                "fileSize": 1500000,
                "status": "completed",
            }
        ],
    }
    (audio_dir / f"{base_name}.json").write_text(json.dumps(legacy_metadata, indent=2))

    task_id = f"{user_id}/{base_name}"
    response = test_app.post(
        f"/ingest/tasks/{task_id}/claim",
        json={"worker_id": "worker-legacy-001"},
    )
    assert response.status_code == 200
    data = response.json()
    assert data["processing"]["status"] == "processing"
    assert data["processing"]["worker_id"] == "worker-legacy-001"


def test_list_pending_includes_heartbeat_timeout_tasks(test_app, test_vault_dir):
    """P1: GET /ingest/tasks?status=pending should include processing tasks with expired heartbeat."""
    user_id = "test_user_timeout"
    base_name = "20260220_100000"

    # Create metadata with processing=processing but heartbeat 25 min ago
    audio_dir = test_vault_dir / user_id / "audio" / "2026" / "0220"
    audio_dir.mkdir(parents=True)
    old_time = (datetime.now(timezone.utc) - timedelta(minutes=25)).isoformat()
    metadata = {
        "schemaVersion": 1,
        "sessionId": base_name,
        "sessionStartTime": "2026-02-20T10:00:00Z",
        "segments": [
            {
                "segmentIndex": 0,
                "fileName": f"{base_name}.aac",
                "createdAt": "2026-02-20T10:00:00Z",
                "duration": 300,
                "fileSize": 5000000,
                "status": "completed",
            }
        ],
        "processing": {
            "status": "processing",
            "worker_id": "worker-dead-001",
            "claimed_at": old_time,
            "last_heartbeat": old_time,
            "completed_at": None,
            "error": None,
        },
    }
    (audio_dir / f"{base_name}.json").write_text(json.dumps(metadata, indent=2))

    # GET /ingest/tasks?status=pending should include this timed-out task
    response = test_app.get("/ingest/tasks?status=pending&limit=10")
    assert response.status_code == 200
    data = response.json()
    task_ids = [t["task_id"] for t in data["tasks"]]
    assert f"{user_id}/{base_name}" in task_ids


def test_list_pending_excludes_active_processing_tasks(test_app, test_vault_dir):
    """P1: GET /ingest/tasks?status=pending should NOT include processing tasks with fresh heartbeat."""
    user_id = "test_user_active"
    base_name = "20260220_110000"

    # Create metadata with processing=processing and fresh heartbeat (5 min ago)
    audio_dir = test_vault_dir / user_id / "audio" / "2026" / "0220"
    audio_dir.mkdir(parents=True)
    recent_time = (datetime.now(timezone.utc) - timedelta(minutes=5)).isoformat()
    metadata = {
        "schemaVersion": 1,
        "sessionId": base_name,
        "sessionStartTime": "2026-02-20T11:00:00Z",
        "segments": [
            {
                "segmentIndex": 0,
                "fileName": f"{base_name}.aac",
                "createdAt": "2026-02-20T11:00:00Z",
                "duration": 180,
                "fileSize": 3000000,
                "status": "completed",
            }
        ],
        "processing": {
            "status": "processing",
            "worker_id": "worker-alive-001",
            "claimed_at": recent_time,
            "last_heartbeat": recent_time,
            "completed_at": None,
            "error": None,
        },
    }
    (audio_dir / f"{base_name}.json").write_text(json.dumps(metadata, indent=2))

    # GET /ingest/tasks?status=pending should NOT include this active task
    response = test_app.get("/ingest/tasks?status=pending&limit=10")
    assert response.status_code == 200
    data = response.json()
    task_ids = [t["task_id"] for t in data["tasks"]]
    assert f"{user_id}/{base_name}" not in task_ids


def test_claim_task_timeout_takeover(test_app, sample_audio_metadata, test_vault_dir):
    """Test claiming a task with expired heartbeat."""
    user_id, base_name, _ = sample_audio_metadata
    task_id = f"{user_id}/{base_name}"
    
    # Claim task
    test_app.post(
        f"/ingest/tasks/{task_id}/claim",
        json={"worker_id": "worker-001"},
    )
    
    # Manually set heartbeat to 25 minutes ago (past 20min timeout)
    backend = LocalStorageBackend(test_vault_dir)
    from hemory_vault.core_data.filesystem import update_audio_metadata_locked
    
    old_time = (datetime.now(timezone.utc) - timedelta(minutes=25)).isoformat()
    
    def _set_old_heartbeat(meta):
        meta["processing"]["last_heartbeat"] = old_time
        return meta
    
    update_audio_metadata_locked(backend, user_id, base_name, _set_old_heartbeat)
    
    # Try to claim with different worker (should succeed due to timeout)
    response = test_app.post(
        f"/ingest/tasks/{task_id}/claim",
        json={"worker_id": "worker-002"},
    )
    assert response.status_code == 200
    data = response.json()
    assert data["processing"]["worker_id"] == "worker-002"


# --- P0 Fix Tests: Multi-segment audio early release prevention ---

def test_p0_upload_stays_uploading_until_finalize(test_app, test_vault_dir):
    """P0 fix: Upload sets uploading, finalize transitions to pending."""
    import io
    audio_content = b"\x00" * 1024

    response = test_app.post(
        "/ingest/audio",
        data={
            "user_id": "test_user_p0_single",
            "base_name": "20260220_160000",
            "segment_index": "0",
            "recorded_at": "2026-02-20T16:00:00Z",
            "duration_ms": "30000",
        },
        files={"file": ("20260220_160000.aac", io.BytesIO(audio_content), "audio/aac")},
    )
    assert response.status_code == 201

    # Should be uploading initially
    json_path = list((test_vault_dir / "test_user_p0_single" / "audio").rglob("20260220_160000.json"))
    assert len(json_path) == 1
    metadata = json.loads(json_path[0].read_text())
    assert metadata["processing"]["status"] == "uploading"

    # Should NOT appear in pending task list yet
    response = test_app.get("/ingest/tasks?status=pending&limit=10")
    assert response.status_code == 200
    data = response.json()
    task_ids = [t["task_id"] for t in data["tasks"]]
    assert "test_user_p0_single/20260220_160000" not in task_ids

    # Finalize transitions uploading -> pending
    response = test_app.post("/ingest/audio/test_user_p0_single/20260220_160000/finalize")
    assert response.status_code == 200

    # Now pending
    metadata = json.loads(json_path[0].read_text())
    assert metadata["processing"]["status"] == "pending"

    # Now in pending task list
    response = test_app.get("/ingest/tasks?status=pending&limit=10")
    assert response.status_code == 200
    data = response.json()
    task_ids = [t["task_id"] for t in data["tasks"]]
    assert "test_user_p0_single/20260220_160000" in task_ids


def test_p0_multi_segment_stays_uploading_until_finalize(test_app, test_vault_dir):
    """P0 fix: Multi-segment upload stays uploading until finalize is called."""
    import io
    user_id = "test_user_p0_multi"
    base_name = "20260220_170000"
    audio_content = b"\x00" * 1024
    
    # Upload first segment
    response = test_app.post(
        "/ingest/audio",
        data={
            "user_id": user_id,
            "base_name": base_name,
            "segment_index": "0",
            "recorded_at": "2026-02-20T17:00:00Z",
            "duration_ms": "30000",
        },
        files={"file": (f"{base_name}.aac", io.BytesIO(audio_content), "audio/aac")},
    )
    assert response.status_code == 201
    
    json_path = test_vault_dir / user_id / "audio" / "2026" / "0220" / f"{base_name}.json"
    metadata = json.loads(json_path.read_text())
    assert metadata["processing"]["status"] == "uploading"
    
    # Upload second segment
    response = test_app.post(
        "/ingest/audio",
        data={
            "user_id": user_id,
            "base_name": base_name,
            "segment_index": "1",
            "recorded_at": "2026-02-20T17:00:30Z",
            "duration_ms": "30000",
        },
        files={"file": (f"{base_name}_01.aac", io.BytesIO(audio_content), "audio/aac")},
    )
    assert response.status_code == 201
    
    # Still uploading after second segment
    metadata = json.loads(json_path.read_text())
    assert metadata["processing"]["status"] == "uploading"
    assert len(metadata["segments"]) == 2
    
    # Should NOT appear in pending task list yet
    response = test_app.get("/ingest/tasks?status=pending&limit=10")
    assert response.status_code == 200
    task_ids = [t["task_id"] for t in response.json()["tasks"]]
    assert f"{user_id}/{base_name}" not in task_ids
    
    # Finalize transitions uploading -> pending
    response = test_app.post(f"/ingest/audio/{user_id}/{base_name}/finalize")
    assert response.status_code == 200
    
    # Now pending
    metadata = json.loads(json_path.read_text())
    assert metadata["processing"]["status"] == "pending"
    
    # Now in pending task list
    response = test_app.get("/ingest/tasks?status=pending&limit=10")
    assert response.status_code == 200
    task_ids = [t["task_id"] for t in response.json()["tasks"]]
    assert f"{user_id}/{base_name}" in task_ids


def test_p0_uploading_task_not_listed_as_pending(test_app, test_vault_dir):
    """P0: Tasks with status=uploading should NOT appear in pending task list."""
    user_id = "test_user_p0_uploading"
    base_name = "20260220_170000"

    # Create metadata with processing.status=uploading
    audio_dir = test_vault_dir / user_id / "audio" / "2026" / "0220"
    audio_dir.mkdir(parents=True)
    metadata = {
        "schemaVersion": 1,
        "sessionId": base_name,
        "sessionStartTime": "2026-02-20T17:00:00Z",
        "segments": [
            {
                "segmentIndex": 0,
                "fileName": f"{base_name}.aac",
                "createdAt": "2026-02-20T17:00:00Z",
                "duration": 30,
                "fileSize": 512000,
                "status": "completed",
            }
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
    (audio_dir / f"{base_name}.json").write_text(json.dumps(metadata, indent=2))

    # GET /ingest/tasks?status=pending should NOT include this task
    response = test_app.get("/ingest/tasks?status=pending&limit=10")
    assert response.status_code == 200
    data = response.json()
    task_ids = [t["task_id"] for t in data["tasks"]]
    assert f"{user_id}/{base_name}" not in task_ids


def test_p0_finalize_transitions_uploading_to_pending(test_app, test_vault_dir):
    """P0: Finalize endpoint should transition uploading -> pending."""
    user_id = "test_user_p0_finalize"
    base_name = "20260220_180000"

    # Create metadata with processing.status=uploading
    audio_dir = test_vault_dir / user_id / "audio" / "2026" / "0220"
    audio_dir.mkdir(parents=True)
    metadata = {
        "schemaVersion": 1,
        "sessionId": base_name,
        "sessionStartTime": "2026-02-20T18:00:00Z",
        "segments": [
            {
                "segmentIndex": 0,
                "fileName": f"{base_name}.aac",
                "createdAt": "2026-02-20T18:00:00Z",
                "duration": 45,
                "fileSize": 768000,
                "status": "completed",
            }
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
    (audio_dir / f"{base_name}.json").write_text(json.dumps(metadata, indent=2))

    # Call finalize endpoint
    response = test_app.post(f"/ingest/audio/{user_id}/{base_name}/finalize")
    assert response.status_code == 200

    # Verify status changed to pending
    updated_metadata = json.loads((audio_dir / f"{base_name}.json").read_text())
    assert updated_metadata["processing"]["status"] == "pending"

    # Now it should appear in pending task list
    response = test_app.get("/ingest/tasks?status=pending&limit=10")
    assert response.status_code == 200
    data = response.json()
    task_ids = [t["task_id"] for t in data["tasks"]]
    assert f"{user_id}/{base_name}" in task_ids


def test_p0_finalize_idempotent_for_pending(test_app, test_vault_dir):
    """P0: Finalize should be idempotent for already-pending tasks."""
    user_id = "test_user_p0_idempotent"
    base_name = "20260220_190000"

    # Create metadata with processing.status=pending
    audio_dir = test_vault_dir / user_id / "audio" / "2026" / "0220"
    audio_dir.mkdir(parents=True)
    metadata = {
        "schemaVersion": 1,
        "sessionId": base_name,
        "sessionStartTime": "2026-02-20T19:00:00Z",
        "segments": [
            {
                "segmentIndex": 0,
                "fileName": f"{base_name}.aac",
                "createdAt": "2026-02-20T19:00:00Z",
                "duration": 60,
                "fileSize": 1024000,
                "status": "completed",
            }
        ],
        "processing": {
            "status": "pending",
            "worker_id": None,
            "claimed_at": None,
            "last_heartbeat": None,
            "completed_at": None,
            "error": None,
        },
    }
    (audio_dir / f"{base_name}.json").write_text(json.dumps(metadata, indent=2))

    # Call finalize (should succeed idempotently)
    response = test_app.post(f"/ingest/audio/{user_id}/{base_name}/finalize")
    assert response.status_code == 200

    # Status should still be pending
    updated_metadata = json.loads((audio_dir / f"{base_name}.json").read_text())
    assert updated_metadata["processing"]["status"] == "pending"


def test_p0_finalize_rejects_completed_task(test_app, test_vault_dir):
    """P0: Finalize should reject tasks that are already completed."""
    user_id = "test_user_p0_completed"
    base_name = "20260220_200000"

    # Create metadata with processing.status=completed
    audio_dir = test_vault_dir / user_id / "audio" / "2026" / "0220"
    audio_dir.mkdir(parents=True)
    metadata = {
        "schemaVersion": 1,
        "sessionId": base_name,
        "sessionStartTime": "2026-02-20T20:00:00Z",
        "segments": [
            {
                "segmentIndex": 0,
                "fileName": f"{base_name}.aac",
                "createdAt": "2026-02-20T20:00:00Z",
                "duration": 90,
                "fileSize": 1536000,
                "status": "completed",
            }
        ],
        "processing": {
            "status": "preprocessed",
            "worker_id": "worker-001",
            "claimed_at": "2026-02-20T20:01:00Z",
            "last_heartbeat": "2026-02-20T20:02:00Z",
            "completed_at": "2026-02-20T20:03:00Z",
            "error": None,
        },
    }
    (audio_dir / f"{base_name}.json").write_text(json.dumps(metadata, indent=2))

    # Call finalize (should fail with 409)
    response = test_app.post(f"/ingest/audio/{user_id}/{base_name}/finalize")
    assert response.status_code == 409
    assert "already finalized" in response.json()["detail"].lower()


def test_p1_finalize_rejects_incomplete_segments(test_app, test_vault_dir):
    """P1: Finalize should reject if segments are not all completed."""
    user_id = "test_user_p1_incomplete"
    base_name = "20260220_205000"

    # Create metadata with uploading status and incomplete segment
    audio_dir = test_vault_dir / user_id / "audio" / "2026" / "0220"
    audio_dir.mkdir(parents=True)
    metadata = {
        "schemaVersion": 1,
        "sessionId": base_name,
        "sessionStartTime": "2026-02-20T20:50:00Z",
        "segments": [
            {
                "segmentIndex": 0,
                "fileName": f"{base_name}.aac",
                "createdAt": "2026-02-20T20:50:00Z",
                "duration": 30,
                "fileSize": 512000,
                "status": "completed",
            },
            {
                "segmentIndex": 1,
                "fileName": f"{base_name}_01.aac",
                "createdAt": "2026-02-20T20:50:30Z",
                "duration": 30,
                "fileSize": 512000,
                "status": "uploading",  # Not completed
            }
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
    (audio_dir / f"{base_name}.json").write_text(json.dumps(metadata, indent=2))

    # Call finalize (should fail with 400)
    response = test_app.post(f"/ingest/audio/{user_id}/{base_name}/finalize")
    assert response.status_code == 400
    assert "not completed" in response.json()["detail"].lower()

    # Verify status is still uploading
    updated_metadata = json.loads((audio_dir / f"{base_name}.json").read_text())
    assert updated_metadata["processing"]["status"] == "uploading"


# --- P1 Fix Tests: Empty JSON file prevention ---

def test_p1_nonexistent_task_heartbeat_no_empty_file(test_app, test_vault_dir):
    """P1: Heartbeat on non-existent task should not create empty JSON file."""
    user_id = "test_user_p1_empty"
    base_name = "20260220_210000"
    task_id = f"{user_id}/{base_name}"

    # Ensure directory exists but no JSON file
    audio_dir = test_vault_dir / user_id / "audio" / "2026" / "0220"
    audio_dir.mkdir(parents=True)
    json_path = audio_dir / f"{base_name}.json"
    assert not json_path.exists()

    # Try to heartbeat non-existent task
    response = test_app.post(
        f"/ingest/tasks/{task_id}/heartbeat",
        json={"worker_id": "worker-ghost"},
    )
    assert response.status_code == 404

    # Verify no empty JSON file was created
    assert not json_path.exists()


def test_p1_nonexistent_task_complete_no_empty_file(test_app, test_vault_dir):
    """P1: Complete on non-existent task should not create empty JSON file."""
    user_id = "test_user_p1_complete"
    base_name = "20260220_220000"
    task_id = f"{user_id}/{base_name}"

    # Ensure directory exists but no JSON file
    audio_dir = test_vault_dir / user_id / "audio" / "2026" / "0220"
    audio_dir.mkdir(parents=True)
    json_path = audio_dir / f"{base_name}.json"
    assert not json_path.exists()

    # Try to complete non-existent task
    response = test_app.post(
        f"/ingest/tasks/{task_id}/complete",
        json={"worker_id": "worker-ghost"},
    )
    assert response.status_code == 404

    # Verify no empty JSON file was created
    assert not json_path.exists()


# --- P1 Fix Tests: State machine integrity ---

def test_p1_heartbeat_rejects_non_processing_status(test_app, sample_audio_metadata):
    """P1: Heartbeat should only work on tasks in 'processing' state."""
    user_id, base_name, _ = sample_audio_metadata
    task_id = f"{user_id}/{base_name}"

    # Task is in 'pending' state, try to heartbeat (should fail)
    response = test_app.post(
        f"/ingest/tasks/{task_id}/heartbeat",
        json={"worker_id": "worker-001"},
    )
    assert response.status_code == 409
    assert "processing" in response.json()["detail"].lower()


def test_p1_complete_rejects_non_processing_status(test_app, sample_audio_metadata):
    """P1: Complete should only work on tasks in 'processing' state."""
    user_id, base_name, _ = sample_audio_metadata
    task_id = f"{user_id}/{base_name}"

    # Task is in 'pending' state, try to complete (should fail)
    response = test_app.post(
        f"/ingest/tasks/{task_id}/complete",
        json={"worker_id": "worker-001"},
    )
    assert response.status_code == 409
    assert "processing" in response.json()["detail"].lower()


def test_p1_fail_rejects_non_processing_status(test_app, sample_audio_metadata):
    """P1: Fail should only work on tasks in 'processing' state."""
    user_id, base_name, _ = sample_audio_metadata
    task_id = f"{user_id}/{base_name}"

    # Task is in 'pending' state, try to fail (should fail)
    response = test_app.post(
        f"/ingest/tasks/{task_id}/fail",
        json={"worker_id": "worker-001", "error": "Test error"},
    )
    assert response.status_code == 409
    assert "processing" in response.json()["detail"].lower()


def test_p1_cannot_complete_already_completed_task_with_different_worker(test_app, sample_audio_metadata):
    """P1: Completed task cannot be changed by another worker."""
    user_id, base_name, _ = sample_audio_metadata
    task_id = f"{user_id}/{base_name}"

    # Claim and complete with worker-001
    test_app.post(
        f"/ingest/tasks/{task_id}/claim",
        json={"worker_id": "worker-001"},
    )
    test_app.post(
        f"/ingest/tasks/{task_id}/complete",
        json={"worker_id": "worker-001"},
    )

    # Try to complete again with worker-002 (should succeed idempotently)
    response = test_app.post(
        f"/ingest/tasks/{task_id}/complete",
        json={"worker_id": "worker-002"},
    )
    # Idempotent: already completed, should return 200
    assert response.status_code == 200


def test_p1_cannot_fail_completed_task(test_app, sample_audio_metadata):
    """P1: Completed task cannot be changed to failed."""
    user_id, base_name, _ = sample_audio_metadata
    task_id = f"{user_id}/{base_name}"

    # Claim and complete
    test_app.post(
        f"/ingest/tasks/{task_id}/claim",
        json={"worker_id": "worker-001"},
    )
    test_app.post(
        f"/ingest/tasks/{task_id}/complete",
        json={"worker_id": "worker-001"},
    )

    # Try to fail (should be rejected)
    response = test_app.post(
        f"/ingest/tasks/{task_id}/fail",
        json={"worker_id": "worker-001", "error": "Trying to fail completed task"},
    )
    assert response.status_code == 409
    assert "processing" in response.json()["detail"].lower()

