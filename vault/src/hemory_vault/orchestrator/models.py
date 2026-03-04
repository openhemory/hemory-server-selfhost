"""Orchestrator data models — Job, JobStep, Artifact, Attempt, Worker."""

from __future__ import annotations

import enum
from datetime import datetime
from typing import Any

from pydantic import BaseModel, Field


# --- Status enums ---

class JobStatus(str, enum.Enum):
    PENDING = "pending"
    RUNNING = "running"
    SUCCEEDED = "succeeded"
    FAILED = "failed"
    CANCELED = "canceled"


class StepStatus(str, enum.Enum):
    QUEUED = "queued"
    QUEUED_CONDITIONAL = "queued_conditional"
    LEASED = "leased"
    RUNNING = "running"
    SUCCEEDED = "succeeded"
    FAILED = "failed"
    CANCELED = "canceled"


class AttemptStatus(str, enum.Enum):
    RUNNING = "running"
    SUCCEEDED = "succeeded"
    FAILED = "failed"


class WorkerStatus(str, enum.Enum):
    IDLE = "idle"
    BUSY = "busy"
    OFFLINE = "offline"


# --- Core models ---

class Job(BaseModel):
    job_id: str
    type: str
    user_id: str
    status: JobStatus = JobStatus.PENDING
    priority: int = 50
    params: dict[str, Any] = Field(default_factory=dict)
    result_uri: str | None = None
    error: str | None = None
    progress: float = 0.0
    created_at: datetime | None = None
    started_at: datetime | None = None
    completed_at: datetime | None = None


class JobStep(BaseModel):
    step_id: str
    job_id: str
    type: str
    name: str
    status: StepStatus = StepStatus.QUEUED
    params: dict[str, Any] | None = None
    depends_on: list[str] = Field(default_factory=list)
    worker_id: str | None = None
    progress: float = 0.0
    created_at: datetime | None = None
    leased_at: datetime | None = None
    completed_at: datetime | None = None
    retry_count: int = 0
    max_retries: int = 3
    shard_index: int | None = None
    shard_total: int | None = None
    trigger_mode: str = "auto"  # "auto" or "manual"


class Artifact(BaseModel):
    artifact_id: str
    step_id: str
    job_id: str
    name: str
    uri: str
    content_hash: str | None = None
    size_bytes: int | None = None
    created_at: datetime | None = None


class Attempt(BaseModel):
    attempt_id: str
    step_id: str
    worker_id: str
    status: AttemptStatus = AttemptStatus.RUNNING
    started_at: datetime | None = None
    completed_at: datetime | None = None
    error: str | None = None


class HardwareInfo(BaseModel):
    gpu_model: str | None = None
    gpu_vram_mb: int | None = None
    cpu_cores: int = 1
    ram_mb: int = 1024


class Worker(BaseModel):
    worker_id: str
    resource_profile: str
    capabilities: list[str] = Field(default_factory=list)
    max_concurrent_tasks: int = 1
    available_slots: int = 1
    hardware: HardwareInfo = Field(default_factory=HardwareInfo)
    status: WorkerStatus = WorkerStatus.IDLE
    last_heartbeat: datetime | None = None
    registered_at: datetime | None = None
    memory_usage: float = 0.0
    gpu_usage: float = 0.0
    active_steps: list[str] = Field(default_factory=list)


# --- API request/response models ---

class JobSubmitRequest(BaseModel):
    type: str
    params: dict[str, Any] = Field(default_factory=dict)
    priority: str = "normal"


class WorkerRegistration(BaseModel):
    worker_id: str
    resource_profile: str
    capabilities: list[str]
    max_concurrent_tasks: int = Field(ge=1)
    hardware: HardwareInfo = Field(default_factory=HardwareInfo)


class WorkerHeartbeat(BaseModel):
    available_slots: int = Field(ge=0)
    active_steps: list[str] = Field(default_factory=list)
    memory_usage: float = 0.0
    gpu_usage: float = 0.0
