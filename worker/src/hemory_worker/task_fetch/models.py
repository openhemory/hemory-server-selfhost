"""Task fetch module data models."""

from __future__ import annotations

from enum import Enum
from typing import Optional

from pydantic import BaseModel, Field, field_validator


class TaskStatus(str, Enum):
    """Task processing status."""

    UPLOADING = "uploading"
    PENDING = "pending"
    PROCESSING = "processing"
    PREPROCESSED = "preprocessed"
    COMPLETED = "completed"
    FAILED = "failed"


class TaskProcessingInfo(BaseModel):
    """Processing state from Vault task metadata."""

    status: TaskStatus = TaskStatus.PENDING
    worker_id: Optional[str] = None
    claimed_at: Optional[str] = None
    last_heartbeat: Optional[str] = None
    completed_at: Optional[str] = None
    error: Optional[str] = None


class AudioSegment(BaseModel):
    """Audio segment information."""

    model_config = {"populate_by_name": True}

    segment_index: int = Field(alias="segmentIndex")
    file_name: str = Field(alias="fileName")
    created_at: str = Field(alias="createdAt")
    duration: float = 0
    file_size: int = Field(default=0, alias="fileSize")
    status: str = "completed"
    preprocess_status: Optional[str] = Field(default=None, alias="preprocessStatus")

    @field_validator("duration", mode="before")
    @classmethod
    def _coerce_duration(cls, v: object) -> float:
        return float(v) if v is not None else 0.0


class Task(BaseModel):
    """Task information from Vault."""

    task_id: str = Field(..., description="Task identifier: {user_id}/{base_name}")
    user_id: str
    base_name: str
    session_start_time: Optional[str] = None
    total_duration_ms: int = 0
    segment_count: int = 0
    processing: TaskProcessingInfo
    
    # Additional fields populated after claiming
    audio_dir: Optional[str] = None
    segments: list[AudioSegment] = Field(default_factory=list)

    @property
    def is_pending(self) -> bool:
        """Check if task is pending."""
        return self.processing.status == TaskStatus.PENDING

    @property
    def is_processing(self) -> bool:
        """Check if task is processing."""
        return self.processing.status == TaskStatus.PROCESSING

    @property
    def is_completed(self) -> bool:
        """Check if task is completed."""
        return self.processing.status == TaskStatus.COMPLETED

    @property
    def is_failed(self) -> bool:
        """Check if task is failed."""
        return self.processing.status == TaskStatus.FAILED


class ClaimTaskRequest(BaseModel):
    """Request to claim a task."""

    worker_id: str


class ClaimTaskResponse(BaseModel):
    """Response from claiming a task."""

    task_id: str
    user_id: str
    base_name: str
    audio_dir: str
    segments: list[dict]
    processing: TaskProcessingInfo
    message: str


class HeartbeatRequest(BaseModel):
    """Request to update task heartbeat."""

    worker_id: str


class HeartbeatResponse(BaseModel):
    """Response from heartbeat update."""

    task_id: str
    last_heartbeat: str
    message: str


class CompleteTaskRequest(BaseModel):
    """Request to mark task as completed."""

    worker_id: str


class CompleteTaskResponse(BaseModel):
    """Response from completing a task."""

    task_id: str
    status: str
    message: str


class FailTaskRequest(BaseModel):
    """Request to mark task as failed."""

    worker_id: str
    error: str


class FailTaskResponse(BaseModel):
    """Response from failing a task."""

    task_id: str
    status: str
    message: str


class ListTasksResponse(BaseModel):
    """Response from listing tasks."""

    tasks: list[Task]
    total: int
