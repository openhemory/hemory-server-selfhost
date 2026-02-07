"""
Transcription Domain Models
"""
from pydantic import BaseModel, Field
from typing import Optional


class UploadTokenRequest(BaseModel):
    segmentType: str = Field(..., description="片段类型: header/footer/full")
    filename: str
    contentType: str = "audio/m4a"
    size: int = Field(..., le=524288000, description="文件大小，最大500MB")
    conversationHash: str


class UploadTokenResponse(BaseModel):
    sessionId: str
    provider: str
    uploadUrl: str
    blobPath: str
    expiresAt: str


class UploadCompleteRequest(BaseModel):
    segmentType: str
    conversationHash: str
    blobPath: str


class DownloadTokenRequest(BaseModel):
    segmentType: str
    conversationHash: str


class DownloadTokenResponse(BaseModel):
    sessionId: str
    provider: str
    downloadUrl: str
    blobPath: str
    expiresAt: str
