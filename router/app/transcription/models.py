"""
Transcription Domain Models

Wire format: camelCase (iOS 兼容)
Python 内部: snake_case (arch/router/spec 规范)
"""
from pydantic import BaseModel, Field

from app.auth.models import CamelModel


class UploadTokenRequest(CamelModel):
    segment_type: str = Field(..., description="片段类型: header/footer/full")
    filename: str
    content_type: str = "audio/m4a"
    size: int = Field(..., le=524288000, description="文件大小，最大500MB")
    conversation_hash: str


class UploadTokenResponse(CamelModel):
    session_id: str
    provider: str
    upload_url: str
    blob_path: str
    expires_at: str


class UploadCompleteRequest(CamelModel):
    segment_type: str
    conversation_hash: str
    blob_path: str


class DownloadTokenRequest(CamelModel):
    segment_type: str
    conversation_hash: str


class DownloadTokenResponse(CamelModel):
    session_id: str
    provider: str
    download_url: str
    blob_path: str
    expires_at: str
