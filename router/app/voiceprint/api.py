"""
Voiceprint Domain API - 声纹管理

安全约束：
- tenant_id = user_id (从 token 提取，防止 IDOR)
- 所有操作限制在当前用户的 tenant 内
"""
from fastapi import APIRouter, HTTPException, Depends, status

from app.shared.auth_middleware import verify_token
from app.shared.logger import setup_logger
from app.voiceprint.models import (
    CreateUserRequest, CreateProfileRequest, UpdateProfileRequest,
    EnrollEmbeddingRequest, SearchEmbeddingRequest,
)
from app.voiceprint.services import get_voiceprint_service

router = APIRouter(tags=["Voiceprint"])
logger = setup_logger("api.voiceprints")


# ── User Endpoints ───────────────────────────────────────────

@router.post("/users")
async def create_user(request: CreateUserRequest, user_id: str = Depends(verify_token)):
    """创建声纹用户（tenant_id = user_id）"""
    tenant_id = user_id  # 安全：从 token 提取
    logger.info(f"Creating voiceprint user for tenant: {tenant_id[:10]}...")
    service = get_voiceprint_service()
    result = await service.create_user(
        tenant_id=tenant_id,
        external_user_id=request.external_user_id,
        name=request.name
    )
    return result


@router.get("/users/{vp_user_id}")
async def get_user(vp_user_id: str, user_id: str = Depends(verify_token)):
    """获取用户详情（仅限自己的 tenant）"""
    service = get_voiceprint_service()
    result = await service.get_user(vp_user_id)
    if not result:
        raise HTTPException(status_code=404, detail="User not found")
    # 安全检查：只能访问自己 tenant 的用户
    if result.get("tenant_id") != user_id:
        raise HTTPException(status_code=403, detail="Access denied")
    return result


# ── Profile Endpoints ────────────────────────────────────────

@router.post("/voiceprints")
async def create_voiceprint(request: CreateProfileRequest, user_id: str = Depends(verify_token)):
    """创建声纹档案（tenant_id = user_id，vp_user_id = user_id）"""
    tenant_id = user_id  # 安全：从 token 提取
    logger.info(f"Creating voiceprint for user: {user_id[:10]}...")
    service = get_voiceprint_service()
    result = await service.create_voiceprint(
        user_id=user_id,  # vp_user_id = user_id
        tenant_id=tenant_id,
        gender=request.gender,
        label=request.label,
        description=request.description
    )
    return result


@router.get("/voiceprints/{voiceprint_id}")
async def get_voiceprint(voiceprint_id: str, user_id: str = Depends(verify_token)):
    """获取声纹详情（仅限自己的 tenant）"""
    service = get_voiceprint_service()
    result = await service.get_voiceprint(voiceprint_id)
    if not result:
        raise HTTPException(status_code=404, detail="Voiceprint not found")
    # 安全检查：只能访问自己 tenant 的声纹
    if result.get("tenant_id") != user_id:
        raise HTTPException(status_code=403, detail="Access denied")
    return result


@router.put("/voiceprints/{voiceprint_id}")
async def update_voiceprint(
    voiceprint_id: str,
    request: UpdateProfileRequest,
    user_id: str = Depends(verify_token)
):
    """更新声纹（仅限自己的 tenant）"""
    tenant_id = user_id  # 安全：从 token 提取
    service = get_voiceprint_service()
    result = await service.update_voiceprint(
        voiceprint_id=voiceprint_id,
        tenant_id=tenant_id,
        label=request.label,
        status=request.status
    )
    if not result:
        raise HTTPException(status_code=404, detail="Voiceprint not found")
    return result


@router.delete("/voiceprints/{voiceprint_id}")
async def delete_voiceprint(voiceprint_id: str, user_id: str = Depends(verify_token)):
    """删除声纹（仅限自己的 tenant）"""
    tenant_id = user_id  # 安全：从 token 提取
    service = get_voiceprint_service()
    success = await service.delete_voiceprint(voiceprint_id, tenant_id)
    if not success:
        raise HTTPException(status_code=404, detail="Voiceprint not found")
    return {"status": "deleted"}


# ── Enroll Endpoints ─────────────────────────────────────────

@router.post("/voiceprints/{voiceprint_id}/enroll_embedding")
async def enroll_embedding(
    voiceprint_id: str,
    request: EnrollEmbeddingRequest,
    user_id: str = Depends(verify_token)
):
    """注册 Embedding 到声纹（仅限自己的 tenant）"""
    tenant_id = user_id  # 安全：从 token 提取
    logger.info(f"Enrolling embedding to voiceprint: {voiceprint_id}")
    service = get_voiceprint_service()

    # 安全检查：验证 voiceprint 属于当前用户
    vp = await service.get_voiceprint(voiceprint_id)
    if not vp or vp.get("tenant_id") != tenant_id:
        raise HTTPException(status_code=403, detail="Access denied")

    if request.embeddings:
        samples_count, centroid_dim = await service.enroll_embeddings(
            voiceprint_id=voiceprint_id,
            tenant_id=tenant_id,
            embeddings=request.embeddings,
            update_mode=request.update_mode
        )
    elif request.embedding:
        samples_count, centroid_dim = await service.enroll_embedding(
            voiceprint_id=voiceprint_id,
            tenant_id=tenant_id,
            embedding=request.embedding,
            update_mode=request.update_mode
        )
    else:
        raise HTTPException(status_code=400, detail="embedding or embeddings required")

    return {"samples_count": samples_count, "centroid_dim": centroid_dim}


# ── Search Endpoint ──────────────────────────────────────────

@router.post("/search_embedding")
async def search_embedding(request: SearchEmbeddingRequest, user_id: str = Depends(verify_token)):
    """1:N 声纹检索（仅限自己的 tenant）"""
    tenant_id = user_id  # 安全：从 token 提取
    logger.info(f"Searching embedding in tenant: {tenant_id[:10]}...")
    service = get_voiceprint_service()

    result = await service.search_embedding(
        tenant_id=tenant_id,
        embedding=request.embedding,
        top_k=request.top_k,
        threshold=request.threshold,
        margin=request.margin,
        return_candidates=request.return_candidates
    )
    return result
