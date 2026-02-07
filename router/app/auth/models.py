"""
Auth Domain Models
"""
from pydantic import BaseModel, Field
from typing import Optional, Dict, Any


class AppleLoginRequest(BaseModel):
    appleUserId: str
    deviceInfo: Optional[Dict[str, Any]] = None
    language: str = "zh-CN"
    apiVersion: str = "2.0"


class AppleLoginResponse(BaseModel):
    token: str
    userId: str
    expiresAt: str


class CreateSessionRequest(BaseModel):
    duration: int = Field(..., ge=1, le=18360, description="音频时长(秒)，最大5.1小时")
    startTime: int = Field(..., description="录音开始时间戳")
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
