"""
Auth Domain Models

Wire format: camelCase (iOS 兼容)
Python 内部: snake_case (arch/router/spec 规范)
通过 Pydantic alias_generator 自动转换
"""
from pydantic import BaseModel, ConfigDict, Field
from typing import Dict, Any


def to_camel(string: str) -> str:
    """snake_case → camelCase"""
    parts = string.split("_")
    return parts[0] + "".join(word.capitalize() for word in parts[1:])


class CamelModel(BaseModel):
    """所有 API 模型的基类：snake_case ↔ camelCase 自动转换"""
    model_config = ConfigDict(
        alias_generator=to_camel,
        populate_by_name=True,
        from_attributes=True,
    )


# ── 认证模型 (JWT) ──────────────────────────────────────────

class AppleLoginRequest(BaseModel):
    """Apple ID 登录请求（字段已是 snake_case，iOS 也用 snake_case 发送）"""
    identity_token: str = Field(..., description="Apple 签发的 identity token (JWT)")
    display_name: str | None = Field(None, description="用户显示名（首次登录时 Apple 提供）")
    email: str | None = Field(None, description="用户邮箱（首次登录时 Apple 提供）")


class TokenResponse(CamelModel):
    """Token 响应（JWT access token + opaque refresh token）"""
    access_token: str = Field(..., description="JWT access token (15 分钟有效期)")
    refresh_token: str = Field(..., description="Opaque refresh token (30 天有效期)")
    token_type: str = Field(default="Bearer", description="Token 类型")
    expires_in: int = Field(..., description="access_token 过期时间（秒）")
    user_id: str = Field(..., description="内部用户 ID")
    vault_endpoint: str | None = Field(None, description="Vault API 地址（已绑定但 Vault 离线时为 null）")
    bound: bool | None = Field(None, description="用户是否已绑定 Vault")


class RefreshTokenRequest(BaseModel):
    """刷新 Token 请求"""
    refresh_token: str = Field(..., description="Refresh token")


class DevLoginRequest(BaseModel):
    """开发模式登录请求（跳过 Apple 验证）"""
    user_id: str | None = Field(None, description="测试用户 ID（可选，不提供则自动生成）")
    display_name: str | None = Field(None, description="用户显示名")
    email: str | None = Field(None, description="用户邮箱")


class AuthSessionResponse(CamelModel):
    """Auth Session 响应"""
    user_id: str
    created_at: int
    last_active_at: int


class SessionValidateRequest(BaseModel):
    """Session 验证请求（Vault 内部调用）"""
    session_id: str = Field(..., description="Auth session ID")


class SessionValidateResponse(CamelModel):
    """Session 验证响应"""
    valid: bool = Field(..., description="Session 是否有效")
    user_id: str | None = Field(None, description="用户 ID（仅 valid=true 时返回）")


# ── Transcription Session 模型 ──────────────────────────────────────────

class CreateSessionRequest(CamelModel):
    """创建转录会话请求"""
    duration: int = Field(..., ge=1, le=18360, description="音频时长(秒)，最大5.1小时")
    start_time: int = Field(..., description="录音开始时间戳")
    metadata: Dict[str, Any] | None = None
    language: str = "zh-CN"


class CreateSessionResponse(CamelModel):
    """创建转录会话响应"""
    session_id: str
    status: str
    requires_preview: bool
    expires_at: str


class TranscribeStatusResponse(CamelModel):
    """转录状态响应"""
    session_id: str
    segment_type: str
    transcribe_job_id: str | None = None
    status: str
    progress: int = 0
    language_code: str | None = None
    completion_time: str | None = None
    failure_reason: str | None = None
    transcript_file_uri: str | None = None
    media_format: str | None = None
    media_sample_rate_hertz: int | None = None
    settings: Dict[str, Any] | None = None
