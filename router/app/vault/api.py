"""
Vault Registry API — Vault endpoint registration and management
"""
from fastapi import APIRouter, HTTPException, Header, Request, status
from typing import Optional

from app.shared.redis import RedisService
from app.shared.config import get_config
from app.shared.logger import setup_logger
from app.vault.models import VaultRegisterRequest, VaultRegisterResponse

router = APIRouter(tags=["Vault Registry"])
redis_service = RedisService()
config = get_config()
logger = setup_logger("api.vault")


@router.post("/vault/register", response_model=VaultRegisterResponse, status_code=201)
async def register_vault(
    request: Request,
    body: VaultRegisterRequest,
    x_service_token: Optional[str] = Header(None),
):
    """
    Vault 注册 endpoint

    - Vault 启动时调用，注册自己的可达地址列表
    - Vault 自己构建完整的 endpoint 列表（包括 tunnel endpoint）
    - 心跳 = 重新注册（全量覆盖），刷新 TTL
    - 使用 X-Service-Token 进行服务间认证
    """
    # Service token 认证 — fail-closed：未配置 token 时拒绝注册（防止匿名伪造 Vault）
    if not config.service_token:
        # 仅显式开启 VAULT_REGISTER_NO_AUTH=true 时允许无 token 注册（本地开发用）
        if config.vault_register_no_auth:
            logger.warning(
                "SERVICE_TOKEN not configured but VAULT_REGISTER_NO_AUTH=true — "
                "allowing unauthenticated vault registration (INSECURE, dev only)"
            )
        else:
            logger.error("SERVICE_TOKEN not configured — rejecting vault registration (fail-closed)")
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail={
                    "error": "SERVICE_TOKEN_NOT_CONFIGURED",
                    "message": "Vault registration is unavailable: SERVICE_TOKEN not configured on Router",
                },
            )
    else:
        if not x_service_token:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail={"error": "MISSING_SERVICE_TOKEN", "message": "Missing X-Service-Token header"},
            )
        if x_service_token != config.service_token:
            logger.warning("Vault registration auth failed: vault_id=%s", body.vault_id[:10])
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail={"error": "INVALID_SERVICE_TOKEN", "message": "Invalid service token"},
            )

    # Use endpoints as provided by Vault (no inference or modification)
    endpoints_data = [
        {"url": ep.url, "type": ep.type.value}
        for ep in body.endpoints
    ]

    # Store in Redis
    try:
        ep_summary = ", ".join(f"{ep['type']}={ep['url']}" for ep in endpoints_data)
        
        redis_service.store_vault_registry(body.vault_id, endpoints_data)
        
        logger.info(
            "Vault registered: vault_id=%s, endpoints_count=%d, endpoints=[%s]",
            body.vault_id[:16], len(endpoints_data), ep_summary,
        )
    except Exception as e:
        logger.error("Failed to store vault registry: vault_id=%s, error=%s", body.vault_id[:16], e)
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={"error": "SERVICE_UNAVAILABLE", "message": "Failed to store registration"},
        )

    return VaultRegisterResponse(
        vault_id=body.vault_id,
        message="Vault registered",
    )
