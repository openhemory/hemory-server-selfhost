"""Integration test fixtures."""

from __future__ import annotations

import pytest

from hemory_worker.config import WorkerConfig
from hemory_worker.task_fetch.models import (
    AudioSegment,
    Task,
    TaskProcessingInfo,
    TaskStatus,
)


@pytest.fixture
def worker_config():
    return WorkerConfig(
        vault_url="http://mock-vault:8034",
        vault_secret="test-secret",
        worker_id="test-worker-001",
        poll_interval=1,
        max_concurrent_tasks=2,
        max_queue_size=5,
    )


@pytest.fixture
def sample_task():
    return Task(
        task_id="user1/recording-2026-01-01",
        user_id="user1",
        base_name="recording-2026-01-01",
        total_duration_ms=30000,
        segment_count=1,
        processing=TaskProcessingInfo(
            status=TaskStatus.PROCESSING, worker_id="test-worker-001"
        ),
        audio_dir="/data/vault/user1/recording-2026-01-01",
        segments=[
            AudioSegment(
                segmentIndex=0,
                fileName="segment_0.aac",
                createdAt="2026-01-01T00:00:00Z",
                duration=30.0,
                fileSize=48000,
            )
        ],
    )
