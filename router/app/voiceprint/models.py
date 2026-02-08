"""
Voiceprint Domain Models

Wire format: camelCase (iOS 兼容)
"""
from pydantic import BaseModel, Field
from typing import List, Dict, Any

from app.auth.models import CamelModel


class CreateUserRequest(CamelModel):
    """创建声纹用户请求（tenant_id 从 token 提取，不信任客户端）"""
    external_user_id: str | None = None
    name: str | None = None


class CreateProfileRequest(CamelModel):
    """创建声纹档案请求（tenant_id 和 user_id 从 token 提取）"""
    gender: str = "he"
    label: str | None = None
    description: str | None = None


class UpdateProfileRequest(CamelModel):
    """更新声纹请求（tenant_id 从 token 提取）"""
    label: str | None = None
    status: str | None = None


class EnrollEmbeddingRequest(CamelModel):
    """注册 Embedding 请求（tenant_id 从 token 提取）"""
    embedding: List[float] | None = None
    embeddings: List[List[float]] | None = None
    update_mode: str = "append"


class SearchEmbeddingRequest(CamelModel):
    """搜索 Embedding 请求（tenant_id 从 token 提取）"""
    embedding: List[float] = Field(..., min_length=256, max_length=256)
    top_k: int = 5
    threshold: float = 0.78
    margin: float = 0.05
    return_candidates: bool = False


class UserResponse(BaseModel):
    user_id: str
    tenant_id: str
    status: str
    created_at: int
    updated_at: int
    external_user_id: str | None = None
    name: str | None = None


class VoiceprintResponse(BaseModel):
    voiceprint_id: str
    user_id: str
    tenant_id: str
    label: str
    status: str
    samples_count: int
    created_at: int
    updated_at: int
    description: str | None = None


class EnrollResponse(BaseModel):
    samples_count: int
    centroid_dim: int


class SearchResult(BaseModel):
    decision: str
    voiceprint_id: str | None = None
    label: str | None = None
    score: float | None = None
    second_score: float | None = None


class SearchResponse(BaseModel):
    tenant_id: str
    result: SearchResult
    candidates: List[Dict[str, Any]] | None = None
