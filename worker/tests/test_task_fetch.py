"""Tests for task fetch module."""

import asyncio
from unittest.mock import AsyncMock, MagicMock, patch

import httpx
import pytest

from hemory_worker.config import WorkerConfig
from hemory_worker.task_fetch.fetcher import TaskFetcher
from hemory_worker.task_fetch.models import Task, TaskStatus


@pytest.fixture
def worker_config():
    """Create test worker configuration."""
    return WorkerConfig(
        vault_url="http://test-vault:8034",
        vault_secret="test-secret",
        worker_id="test-worker-001",
        poll_interval=1,
    )


@pytest.fixture
def task_fetcher(worker_config):
    """Create task fetcher instance."""
    return TaskFetcher(worker_config)


def test_task_fetcher_client_disables_env_proxy(worker_config):
    """Vault client should not inherit system proxy env by default."""
    with patch("hemory_worker.task_fetch.fetcher.httpx.AsyncClient") as mock_async_client:
        TaskFetcher(worker_config)
        assert mock_async_client.call_args is not None
        assert mock_async_client.call_args.kwargs["trust_env"] is False


@pytest.fixture
def sample_task_data():
    """Sample task data from Vault API."""
    return {
        "task_id": "user123/20260220_140000",
        "user_id": "user123",
        "base_name": "20260220_140000",
        "session_start_time": "2026-02-20T14:00:00Z",
        "total_duration_ms": 60000,
        "segment_count": 1,
        "processing": {
            "status": "pending",
            "worker_id": None,
            "claimed_at": None,
            "last_heartbeat": None,
            "completed_at": None,
            "error": None,
        },
    }


@pytest.fixture
def sample_claim_response():
    """Sample claim task response from Vault API."""
    return {
        "task_id": "user123/20260220_140000",
        "user_id": "user123",
        "base_name": "20260220_140000",
        "audio_dir": "user123/audio/2026/0220",
        "segments": [
            {
                "segmentIndex": 0,
                "fileName": "20260220_140000.aac",
                "createdAt": "2026-02-20T14:00:00Z",
                "duration": 60,
                "fileSize": 1024000,
                "status": "completed",
            }
        ],
        "processing": {
            "status": "processing",
            "worker_id": "test-worker-001",
            "claimed_at": "2026-02-20T14:01:00Z",
            "last_heartbeat": "2026-02-20T14:01:00Z",
            "completed_at": None,
            "error": None,
        },
        "message": "Task claimed by worker test-worker-001",
    }


@pytest.mark.asyncio
async def test_list_tasks_success(task_fetcher, sample_task_data):
    """Test successfully listing tasks from Vault."""
    mock_response = MagicMock()
    mock_response.json.return_value = {
        "tasks": [sample_task_data],
        "total": 1,
    }
    mock_response.raise_for_status = MagicMock()

    with patch.object(task_fetcher.client, "get", return_value=mock_response) as mock_get:
        tasks = await task_fetcher.list_tasks(status="pending", limit=10)

        assert len(tasks) == 1
        assert tasks[0].task_id == "user123/20260220_140000"
        assert tasks[0].user_id == "user123"
        assert tasks[0].processing.status == TaskStatus.PENDING

        mock_get.assert_called_once()
        call_args = mock_get.call_args
        assert call_args[0][0] == "http://test-vault:8034/ingest/tasks"
        assert call_args[1]["params"] == {"status": "pending", "limit": 10, "worker_id": "test-worker-001"}


@pytest.mark.asyncio
async def test_list_tasks_empty(task_fetcher):
    """Test listing tasks when no tasks available."""
    mock_response = MagicMock()
    mock_response.json.return_value = {"tasks": [], "total": 0}
    mock_response.raise_for_status = MagicMock()

    with patch.object(task_fetcher.client, "get", return_value=mock_response):
        tasks = await task_fetcher.list_tasks()
        assert len(tasks) == 0


@pytest.mark.asyncio
async def test_list_tasks_http_error(task_fetcher):
    """Test handling HTTP errors when listing tasks."""
    mock_response = MagicMock()
    mock_response.status_code = 500
    mock_response.raise_for_status.side_effect = httpx.HTTPStatusError(
        "Server error", request=MagicMock(), response=mock_response
    )

    with patch.object(task_fetcher.client, "get", return_value=mock_response):
        with pytest.raises(httpx.HTTPStatusError):
            await task_fetcher.list_tasks()


@pytest.mark.asyncio
async def test_claim_task_success(task_fetcher, sample_claim_response):
    """Test successfully claiming a task."""
    mock_response = MagicMock()
    mock_response.json.return_value = sample_claim_response
    mock_response.raise_for_status = MagicMock()

    with patch.object(task_fetcher.client, "post", return_value=mock_response) as mock_post:
        task = await task_fetcher.claim_task("user123/20260220_140000")

        assert task is not None
        assert task.task_id == "user123/20260220_140000"
        assert task.processing.status == TaskStatus.PROCESSING
        assert task.processing.worker_id == "test-worker-001"
        assert task.audio_dir == "user123/audio/2026/0220"

        mock_post.assert_called_once()
        call_args = mock_post.call_args
        assert call_args[0][0] == "http://test-vault:8034/ingest/tasks/user123/20260220_140000/claim"
        assert call_args[1]["json"]["worker_id"] == "test-worker-001"


@pytest.mark.asyncio
async def test_claim_task_conflict(task_fetcher):
    """Test claiming a task that's already claimed (409 Conflict)."""
    mock_response = MagicMock()
    mock_response.status_code = 409
    mock_response.raise_for_status.side_effect = httpx.HTTPStatusError(
        "Conflict", request=MagicMock(), response=mock_response
    )

    with patch.object(task_fetcher.client, "post", return_value=mock_response):
        task = await task_fetcher.claim_task("user123/20260220_140000")
        assert task is None


@pytest.mark.asyncio
async def test_claim_task_other_http_error(task_fetcher):
    """Test claiming a task with non-409 HTTP error."""
    mock_response = MagicMock()
    mock_response.status_code = 500
    mock_response.raise_for_status.side_effect = httpx.HTTPStatusError(
        "Server error", request=MagicMock(), response=mock_response
    )

    with patch.object(task_fetcher.client, "post", return_value=mock_response):
        with pytest.raises(httpx.HTTPStatusError):
            await task_fetcher.claim_task("user123/20260220_140000")


@pytest.mark.asyncio
async def test_heartbeat_task_success(task_fetcher):
    """Test successfully updating task heartbeat."""
    mock_response = MagicMock()
    mock_response.json.return_value = {
        "task_id": "user123/20260220_140000",
        "last_heartbeat": "2026-02-20T14:05:00Z",
        "message": "Heartbeat updated",
    }
    mock_response.raise_for_status = MagicMock()

    with patch.object(task_fetcher.client, "post", return_value=mock_response):
        result = await task_fetcher.heartbeat_task("user123/20260220_140000")
        assert result is True


@pytest.mark.asyncio
async def test_heartbeat_task_worker_mismatch(task_fetcher):
    """Test heartbeat with worker ID mismatch (403)."""
    mock_response = MagicMock()
    mock_response.status_code = 403
    mock_response.raise_for_status.side_effect = httpx.HTTPStatusError(
        "Forbidden", request=MagicMock(), response=mock_response
    )

    with patch.object(task_fetcher.client, "post", return_value=mock_response):
        result = await task_fetcher.heartbeat_task("user123/20260220_140000")
        assert result is False


@pytest.mark.asyncio
async def test_heartbeat_task_not_found(task_fetcher):
    """Test heartbeat for non-existent task (404)."""
    mock_response = MagicMock()
    mock_response.status_code = 404
    mock_response.raise_for_status.side_effect = httpx.HTTPStatusError(
        "Not found", request=MagicMock(), response=mock_response
    )

    with patch.object(task_fetcher.client, "post", return_value=mock_response):
        result = await task_fetcher.heartbeat_task("user123/20260220_140000")
        assert result is False


@pytest.mark.asyncio
async def test_complete_task_success(task_fetcher):
    """Test successfully completing a task."""
    mock_response = MagicMock()
    mock_response.json.return_value = {
        "task_id": "user123/20260220_140000",
        "status": "completed",
        "message": "Task completed",
    }
    mock_response.raise_for_status = MagicMock()

    with patch.object(task_fetcher.client, "post", return_value=mock_response):
        result = await task_fetcher.complete_task("user123/20260220_140000")
        assert result is True


@pytest.mark.asyncio
async def test_complete_task_http_error(task_fetcher):
    """Test completing a task with HTTP error."""
    mock_response = MagicMock()
    mock_response.status_code = 500
    mock_response.raise_for_status.side_effect = httpx.HTTPStatusError(
        "Server error", request=MagicMock(), response=mock_response
    )

    with patch.object(task_fetcher.client, "post", return_value=mock_response):
        result = await task_fetcher.complete_task("user123/20260220_140000")
        assert result is False


@pytest.mark.asyncio
async def test_fail_task_success(task_fetcher):
    """Test successfully marking a task as failed."""
    mock_response = MagicMock()
    mock_response.json.return_value = {
        "task_id": "user123/20260220_140000",
        "status": "failed",
        "message": "Task failed",
    }
    mock_response.raise_for_status = MagicMock()

    with patch.object(task_fetcher.client, "post", return_value=mock_response):
        result = await task_fetcher.fail_task("user123/20260220_140000", "Test error")
        assert result is True


@pytest.mark.asyncio
async def test_fail_task_http_error(task_fetcher):
    """Test failing a task with HTTP error."""
    mock_response = MagicMock()
    mock_response.status_code = 500
    mock_response.raise_for_status.side_effect = httpx.HTTPStatusError(
        "Server error", request=MagicMock(), response=mock_response
    )

    with patch.object(task_fetcher.client, "post", return_value=mock_response):
        result = await task_fetcher.fail_task("user123/20260220_140000", "Test error")
        assert result is False


@pytest.mark.asyncio
async def test_fetch_and_claim_tasks_success(task_fetcher, sample_task_data, sample_claim_response):
    """Test the full fetch and claim flow."""
    # Mock list_tasks
    list_response = MagicMock()
    list_response.json.return_value = {"tasks": [sample_task_data], "total": 1}
    list_response.raise_for_status = MagicMock()

    # Mock claim_task
    claim_response = MagicMock()
    claim_response.json.return_value = sample_claim_response
    claim_response.raise_for_status = MagicMock()

    with patch.object(task_fetcher.client, "get", return_value=list_response):
        with patch.object(task_fetcher.client, "post", return_value=claim_response):
            await task_fetcher._fetch_and_claim_tasks()
            # Should have attempted to claim the task


@pytest.mark.asyncio
async def test_fetch_and_claim_tasks_no_tasks(task_fetcher):
    """Test fetch and claim when no tasks available."""
    mock_response = MagicMock()
    mock_response.json.return_value = {"tasks": [], "total": 0}
    mock_response.raise_for_status = MagicMock()

    with patch.object(task_fetcher.client, "get", return_value=mock_response):
        await task_fetcher._fetch_and_claim_tasks()
        # Should complete without errors


@pytest.mark.asyncio
async def test_fetch_and_claim_tasks_auth_failure(task_fetcher):
    """Test fetch and claim with authentication failure (401)."""
    mock_response = MagicMock()
    mock_response.status_code = 401
    mock_response.raise_for_status.side_effect = httpx.HTTPStatusError(
        "Unauthorized", request=MagicMock(), response=mock_response
    )

    with patch.object(task_fetcher.client, "get", return_value=mock_response):
        await task_fetcher._fetch_and_claim_tasks()
        # Should stop the fetcher
        assert task_fetcher.running is False


@pytest.mark.asyncio
async def test_fetch_and_claim_tasks_network_error(task_fetcher):
    """Test fetch and claim with network error."""
    with patch.object(
        task_fetcher.client, "get", side_effect=httpx.RequestError("Connection failed")
    ):
        await task_fetcher._fetch_and_claim_tasks()
        # Should log warning and continue


@pytest.mark.asyncio
async def test_start_stop_fetcher(task_fetcher):
    """Test starting and stopping the task fetcher."""
    # Mock the poll loop to avoid actual polling
    with patch.object(task_fetcher, "_poll_loop", new_callable=AsyncMock):
        await task_fetcher.start()
        assert task_fetcher.running is True

        await task_fetcher.stop()
        assert task_fetcher.running is False


@pytest.mark.asyncio
async def test_build_headers_with_secret(worker_config):
    """Test building headers with vault secret."""
    fetcher = TaskFetcher(worker_config)
    headers = fetcher._build_headers()

    assert headers["Content-Type"] == "application/json"
    assert headers["X-Ingest-Secret"] == "test-secret"


@pytest.mark.asyncio
async def test_build_headers_without_secret():
    """Test building headers without vault secret."""
    config = WorkerConfig(vault_url="http://test-vault:8034", vault_secret="")
    fetcher = TaskFetcher(config)
    headers = fetcher._build_headers()

    assert headers["Content-Type"] == "application/json"
    assert "X-Ingest-Secret" not in headers
