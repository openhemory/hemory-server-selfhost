"""
Summary Domain Models

Wire format: camelCase (iOS 兼容)
"""
from pydantic import BaseModel, Field
from typing import Dict, Any

from app.auth.models import CamelModel


class SummaryRequest(BaseModel):
    """摘要请求（iOS 使用 snake_case 发送）"""
    text: str = Field(..., description="转录文本内容")
    segment_duration_seconds: int | None = Field(180, description="片段时长(秒)")
    max_length: int | None = Field(200, description="摘要最大字数")
    language: str = Field("zh-CN", description="输出语言")


class SummaryResponse(BaseModel):
    """摘要响应（匹配 iOS 期望的字段）"""
    summary: str
    model: str  # iOS 期望此字段
    category: str | None = None
    tags: list[str] | None = None
    usage: Dict[str, Any] | None = None
