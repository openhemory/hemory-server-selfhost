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


class IngestAudioResponse(BaseModel):
    """POST /ingest/audio response body."""

    base_name: str
    segment_index: int
    path: str
    status: str
    message: str


class InitChunkedUploadRequest(BaseModel):
    """POST /ingest/audio/init request body."""

    user_id: str
    base_name: str
    segment_index: int
    recorded_at: str
    duration_ms: int
    source: str
    total_size: int
    file_crc32: str  # hex string


class InitChunkedUploadResponse(BaseModel):
    """POST /ingest/audio/init response body."""

    upload_id: str
    chunk_size: int
    message: str


class UploadChunkResponse(BaseModel):
    """PUT /ingest/audio/chunk response body."""

    upload_id: str
    chunk_index: int
    status: str
    message: str


class CompleteChunkedUploadRequest(BaseModel):
    """POST /ingest/audio/complete request body."""

    upload_id: str
    file_crc32: str  # hex string


class CompleteChunkedUploadResponse(BaseModel):
    """POST /ingest/audio/complete response body."""

    base_name: str
    segment_index: int
    path: str
    status: str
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


class AudioSegmentInfo(BaseModel):
    """Info about a single uploaded audio segment."""

    base_name: str
    segment_index: int
    file_name: str
    file_size: int


class ListAudioSegmentsResponse(BaseModel):
    """GET /ingest/audio/segments response body."""

    segments: list[AudioSegmentInfo]
    total: int


class HealthResponse(BaseModel):
    """GET /health response body."""

    status: str
    storage_writable: bool
    voiceprint_model_loaded: bool
    conversation_count: Optional[int] = None
    version: str
