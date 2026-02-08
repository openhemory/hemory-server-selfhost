"""API request and response models."""

from __future__ import annotations

from typing import Literal, Optional

from pydantic import BaseModel, Field, field_validator

from hemory_vault.core_data.filesystem import CONV_ID_PATTERN


class IngestTranscriptionRequest(BaseModel):
    """POST /ingest/transcription request body."""

    user_id: str = Field(..., description="User identifier (hash)")
    conv_id: str = Field(..., description="Conversation ID (conv_YYYYMMDD_HHmmss[_NN])")
    recorded_at: str = Field(..., description="Recording timestamp (ISO 8601)")
    source: str = Field(default="unknown", description="Audio source identifier")
    duration_ms: Optional[int] = Field(default=None, description="Audio duration in ms")
    srt_content: str = Field(..., description="SRT transcription content")
    language: Optional[str] = Field(default=None, description="Detected language code")
    audio_path: Optional[str] = Field(default=None, description="Original audio file reference path")

    @field_validator("conv_id")
    @classmethod
    def validate_conv_id(cls, v: str) -> str:
        if not CONV_ID_PATTERN.match(v):
            raise ValueError(f"Invalid conv_id format: {v}. Expected conv_YYYYMMDD_HHmmss[_NN]")
        return v


class IngestTranscriptionResponse(BaseModel):
    """POST /ingest/transcription response body."""

    conv_id: str
    path: str
    status: str
    utterance_count: int
    message: str


class AgentResultRequest(BaseModel):
    """POST /ingest/agent-result request body."""

    user_id: str = Field(..., description="User identifier")
    conv_id: str = Field(..., description="Conversation ID")
    agent_name: str = Field(..., description="Agent name")
    content: str = Field(..., description="Agent result content")
    file_ext: str = Field(default="md", description="File extension")

    @field_validator("conv_id")
    @classmethod
    def validate_conv_id(cls, v: str) -> str:
        if not CONV_ID_PATTERN.match(v):
            raise ValueError(f"Invalid conv_id format: {v}")
        return v


class AgentResultResponse(BaseModel):
    """POST /ingest/agent-result response body."""

    path: str
    message: str


StepStatus = Literal["pending", "processing", "completed", "failed", "skipped"]


class ProcessingStepStatus(BaseModel):
    """Status of a single post-processing step."""

    step: str
    status: StepStatus
    error: Optional[str] = None


class IngestStatusResponse(BaseModel):
    """GET /ingest/status/{conv_id} response body."""

    conv_id: str
    overall_status: str
    steps: list[ProcessingStepStatus]


class HealthResponse(BaseModel):
    """GET /health response body."""

    status: str
    storage_writable: bool
    voiceprint_model_loaded: bool
    conversation_count: Optional[int] = None
    version: str
