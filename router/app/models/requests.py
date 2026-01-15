"""
Request/Response Models
"""
from pydantic import BaseModel, Field
from typing import Optional, Dict, Any


class CreateSessionRequest(BaseModel):
    duration: int = Field(..., ge=1, le=18360)
    startTime: int
    metadata: Optional[Dict[str, Any]] = None
    language: str = "zh-CN"


class CreateSessionResponse(BaseModel):
    sessionId: str
    status: str
    requiresPreview: bool
    expiresAt: str


class TranscribeStatusResponse(BaseModel):
    sessionId: str
    segmentType: str
    transcribeJobId: Optional[str] = None
    status: str
    progress: int = 0
    languageCode: Optional[str] = None
    completionTime: Optional[str] = None
    failureReason: Optional[str] = None
    transcriptFileUri: Optional[str] = None
    mediaFormat: Optional[str] = None
    mediaSampleRateHertz: Optional[int] = None
    settings: Optional[Dict[str, Any]] = None
