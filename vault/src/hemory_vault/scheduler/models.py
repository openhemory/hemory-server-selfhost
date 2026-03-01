"""Scheduler data models."""

from __future__ import annotations

import enum
from datetime import datetime
from typing import Any

from pydantic import BaseModel, Field


class TaskStatus(str, enum.Enum):
    SUBMITTED = "submitted"
    QUEUED = "queued"
    ASSIGNED = "assigned"
    PROCESSING = "processing"
    COMPLETED = "completed"
    FAILED = "failed"
    CANCELLED = "cancelled"


class TaskPriority(int, enum.Enum):
    URGENT = 0
    HIGH = 25
    NORMAL = 50
    LOW = 75


class WorkerStatus(str, enum.Enum):
    IDLE = "idle"
    BUSY = "busy"
    OFFLINE = "offline"


class HardwareInfo(BaseModel):
    gpu_model: str | None = None
    gpu_vram_mb: int | None = None
    cpu_cores: int = 1
    ram_mb: int = 1024


class WorkerRegistration(BaseModel):
    worker_id: str
    resource_profile: str
    capabilities: list[str]
    max_concurrent_tasks: int = Field(ge=1)
    hardware: HardwareInfo = Field(default_factory=HardwareInfo)


class WorkerHeartbeat(BaseModel):
    active_tasks: list[str] = Field(default_factory=list)
    available_slots: int = Field(ge=0)
    memory_usage: float = 0.0
    gpu_usage: float = 0.0


class TaskSubmitRequest(BaseModel):
    type: str
    params: dict[str, Any] = Field(default_factory=dict)
    priority: str = "normal"


class TaskTypeConfig(BaseModel):
    mode: str  # "sync" | "async"
    min_profile: str = "cpu-only"
    preferred_profile: str = "cpu-only"
    fallback_to_cpu: bool = True
    estimated_duration_factor: float = 1.0


class Task(BaseModel):
    task_id: str
    type: str
    user_id: str
    status: TaskStatus = TaskStatus.QUEUED
    priority: int = TaskPriority.NORMAL
    params: dict[str, Any] = Field(default_factory=dict)
    result: dict[str, Any] | None = None
    error: str | None = None
    progress: float = 0.0
    step: str | None = None
    worker_id: str | None = None
    resource_requirement: dict[str, Any] | None = None
    created_at: datetime | None = None
    assigned_at: datetime | None = None
    completed_at: datetime | None = None
    updated_at: datetime | None = None
    retry_count: int = 0
    max_retries: int = 3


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
    active_tasks: list[str] = Field(default_factory=list)
