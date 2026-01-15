"""
Voiceprint API - 声纹管理
"""
from fastapi import APIRouter, HTTPException, Depends, status
from pydantic import BaseModel, Field
from typing import Optional, List
import uuid

from app.auth.middleware import verify_token
from app.services.voiceprint_service import VoiceprintService, get_voiceprint_service
from app.utils.logger import setup_logger

router = APIRouter(tags=["Voiceprint"])
logger = setup_logger("api.voiceprints")


# Request/Response Models
class CreateUserRequest(BaseModel):
    tenant_id: str
    external_user_id: Optional[str] = None
    name: Optional[str] = None


class CreateProfileRequest(BaseModel):
    tenant_id: str
    user_id: str
    gender: str = "he"
    label: Optional[str] = None
    description: Optional[str] = None


class UpdateProfileRequest(BaseModel):
    tenant_id: str
    label: Optional[str] = None
    status: Optional[str] = None


class EnrollEmbeddingRequest(BaseModel):
    tenant_id: str
    embedding: Optional[List[float]] = None
    embeddings: Optional[List[List[float]]] = None
    update_mode: str = "append"


class SearchEmbeddingRequest(BaseModel):
    tenant_id: str
    embedding: List[float] = Field(..., min_length=256, max_length=256)
    top_k: int = 5
    threshold: float = 0.78
    margin: float = 0.05
    return_candidates: bool = False


# User Endpoints
@router.post("/users")
async def create_user(request: CreateUserRequest, user_id: str = Depends(verify_token)):
    """创建声纹用户"""
    logger.info(f"Creating voiceprint user for tenant: {request.tenant_id}")
    service = get_voiceprint_service()
    result = await service.create_user(
        tenant_id=request.tenant_id,
        external_user_id=request.external_user_id,
        name=request.name
    )
    return result


@router.get("/users/{vp_user_id}")
async def get_user(vp_user_id: str, user_id: str = Depends(verify_token)):
    """获取用户详情"""
    service = get_voiceprint_service()
    result = await service.get_user(vp_user_id)
    if not result:
        raise HTTPException(status_code=404, detail="User not found")
    return result


# Profile Endpoints
@router.post("/voiceprints")
async def create_voiceprint(request: CreateProfileRequest, user_id: str = Depends(verify_token)):
    """创建声纹档案"""
    logger.info(f"Creating voiceprint for user: {request.user_id}")
    service = get_voiceprint_service()
    result = await service.create_voiceprint(
        user_id=request.user_id,
        tenant_id=request.tenant_id,
        gender=request.gender,
        label=request.label,
        description=request.description
    )
    return result


@router.get("/voiceprints/{voiceprint_id}")
async def get_voiceprint(voiceprint_id: str, tenant_id: str, user_id: str = Depends(verify_token)):
    """获取声纹详情"""
    service = get_voiceprint_service()
    result = await service.get_voiceprint(voiceprint_id)
    if not result:
        raise HTTPException(status_code=404, detail="Voiceprint not found")
    return result


@router.put("/voiceprints/{voiceprint_id}")
async def update_voiceprint(
    voiceprint_id: str, 
    request: UpdateProfileRequest, 
    user_id: str = Depends(verify_token)
):
    """更新声纹"""
    service = get_voiceprint_service()
    result = await service.update_voiceprint(
        voiceprint_id=voiceprint_id,
        tenant_id=request.tenant_id,
        label=request.label,
        status=request.status
    )
    if not result:
        raise HTTPException(status_code=404, detail="Voiceprint not found")
    return result


@router.delete("/voiceprints/{voiceprint_id}")
async def delete_voiceprint(voiceprint_id: str, tenant_id: str, user_id: str = Depends(verify_token)):
    """删除声纹"""
    service = get_voiceprint_service()
    success = await service.delete_voiceprint(voiceprint_id, tenant_id)
    if not success:
        raise HTTPException(status_code=404, detail="Voiceprint not found")
    return {"status": "deleted"}


# Enroll Endpoints
@router.post("/voiceprints/{voiceprint_id}/enroll_embedding")
async def enroll_embedding(
    voiceprint_id: str,
    request: EnrollEmbeddingRequest,
    user_id: str = Depends(verify_token)
):
    """注册 Embedding 到声纹"""
    logger.info(f"Enrolling embedding to voiceprint: {voiceprint_id}")
    service = get_voiceprint_service()
    
    if request.embeddings:
        # 批量注册
        samples_count, centroid_dim = await service.enroll_embeddings(
            voiceprint_id=voiceprint_id,
            tenant_id=request.tenant_id,
            embeddings=request.embeddings,
            update_mode=request.update_mode
        )
    elif request.embedding:
        # 单个注册
        samples_count, centroid_dim = await service.enroll_embedding(
            voiceprint_id=voiceprint_id,
            tenant_id=request.tenant_id,
            embedding=request.embedding,
            update_mode=request.update_mode
        )
    else:
        raise HTTPException(status_code=400, detail="embedding or embeddings required")
    
    return {"samples_count": samples_count, "centroid_dim": centroid_dim}


# Search Endpoint
@router.post("/search_embedding")
async def search_embedding(request: SearchEmbeddingRequest, user_id: str = Depends(verify_token)):
    """1:N 声纹检索"""
    logger.info(f"Searching embedding in tenant: {request.tenant_id}")
    service = get_voiceprint_service()
    
    result = await service.search_embedding(
        tenant_id=request.tenant_id,
        embedding=request.embedding,
        top_k=request.top_k,
        threshold=request.threshold,
        margin=request.margin,
        return_candidates=request.return_candidates
    )
    return result
