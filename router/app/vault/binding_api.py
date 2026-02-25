"""
Vault Binding API — 用户绑定 Vault 和查询绑定状态
"""
from fastapi import APIRouter, HTTPException, Depends, status
import httpx

from app.shared.redis import RedisService
from app.shared.config import get_config
from app.shared.auth_middleware import verify_token
from app.shared.logger import setup_logger
from app.vault.binding_service import BindingService
from app.vault.models import (
    VaultBindRequest,
    VaultBindResponse,
    VaultBindingStatusResponse,
)

router = APIRouter(tags=["Vault Binding"])
config = get_config()
logger = setup_logger("api.vault.binding")

CLAIM_VERIFY_TIMEOUT = 5.0


@router.post("/vault/bind", response_model=VaultBindResponse, status_code=201)
async def bind_vault(body: VaultBindRequest, user_id: str = Depends(verify_token)):
    """绑定用户到 Vault（扫码自部署 或 SaaS 自动分配）"""
    binding_service = BindingService()

    # 检查是否已绑定（快速路径）
    if binding_service.is_user_bound(user_id):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={"error": "ALREADY_BOUND", "message": "User is already bound to a vault"},
        )

    if body.source == "self_hosted":
        return await _bind_self_hosted(user_id, body, binding_service)
    elif body.source == "saas":
        return _bind_saas(user_id, binding_service)
    else:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail={"error": "INVALID_SOURCE", "message": "source must be 'self_hosted' or 'saas'"},
        )


async def _bind_self_hosted(
    user_id: str, body: VaultBindRequest, binding_service: BindingService
) -> VaultBindResponse:
    """扫码绑定自部署 Vault"""
    if not body.vault_id or not body.claim_token:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail={"error": "MISSING_FIELDS", "message": "vault_id and claim_token required for self_hosted"},
        )

    redis_service = RedisService()

    # 1. 通过 vault registry 查找 endpoint
    registry = redis_service.get_vault_registry(body.vault_id)
    if not registry:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={"error": "VAULT_NOT_FOUND", "message": "Vault is not online or not registered"},
        )

    endpoints = registry.get("endpoints", [])
    if not endpoints:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={"error": "VAULT_NOT_FOUND", "message": "Vault has no endpoints"},
        )

    # 2. 按优先级遍历 endpoints，任一成功即绑定
    sorted_endpoints = _sort_endpoints_by_priority(endpoints)
    verify_result = None
    vault_url = None
    unreachable_count = 0
    invalid_count = 0

    for ep in sorted_endpoints:
        ep_url = ep["url"]
        try:
            result = await _verify_claim_token(ep_url, body.claim_token)
            if result.get("valid"):
                verify_result = result
                vault_url = ep_url
                break
            else:
                invalid_count += 1
        except HTTPException:
            unreachable_count += 1
            logger.warning("Claim verify unreachable for endpoint %s (type=%s), trying next", ep_url, ep.get("type"))
            continue

    if verify_result is None or vault_url is None:
        if invalid_count == 0 and unreachable_count > 0:
            raise HTTPException(
                status_code=status.HTTP_502_BAD_GATEWAY,
                detail={"error": "VAULT_UNREACHABLE", "message": "All vault endpoints are unreachable"},
            )
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail={"error": "INVALID_CLAIM_TOKEN", "message": "Claim token is invalid or expired"},
        )

    vault_name = verify_result.get("vault_name", "Hemory Vault")

    # 3. 创建绑定（原子：INSERT OR IGNORE，并发竞态返回 None → 409）
    record = binding_service.bind_user_to_vault(
        user_id=user_id,
        vault_id=body.vault_id,
        source="self_hosted",
        vault_name=vault_name,
    )
    if record is None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={"error": "ALREADY_BOUND", "message": "User is already bound to a vault"},
        )

    return VaultBindResponse(
        bound=True,
        vault_id=body.vault_id,
        vault_name=vault_name,
        source="self_hosted",
        vault_endpoint=vault_url,
    )


def _bind_saas(user_id: str, binding_service: BindingService) -> VaultBindResponse:
    """SaaS 自动分配 Vault — 使用平台配置的默认 Vault，不从动态注册表选取"""
    # SaaS 绑定使用固定的平台 Vault，不扫描 registry（registry 包含自部署 vault，
    # 从中选取会导致跨租户误绑定）
    vault_id = "saas-default"
    vault_name = "Hemory Cloud"

    record = binding_service.bind_user_to_vault(
        user_id=user_id,
        vault_id=vault_id,
        source="saas",
        vault_name=vault_name,
    )
    if record is None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={"error": "ALREADY_BOUND", "message": "User is already bound to a vault"},
        )

    return VaultBindResponse(
        bound=True,
        vault_id=vault_id,
        vault_name=vault_name,
        source="saas",
        vault_endpoint=config.default_vault_url,
    )


async def _verify_claim_token(vault_url: str, claim_token: str) -> dict:
    """回调 Vault /claim/verify 验证 claim token"""
    url = f"{vault_url.rstrip('/')}/claim/verify"
    headers = {}
    if config.service_token:
        headers["X-Service-Token"] = config.service_token

    try:
        async with httpx.AsyncClient(timeout=CLAIM_VERIFY_TIMEOUT) as client:
            resp = await client.post(url, json={"claim_token": claim_token}, headers=headers)

        if resp.status_code == 200:
            return resp.json()

        # 5xx / 401: 服务端错误或 service token 配置问题，视为不可达
        if resp.status_code >= 500 or resp.status_code == 401:
            logger.error("Claim verify service error: vault_url=%s, status=%d", vault_url, resp.status_code)
            raise HTTPException(
                status_code=status.HTTP_502_BAD_GATEWAY,
                detail={"error": "VAULT_UNREACHABLE", "message": f"Vault returned HTTP {resp.status_code}"},
            )

        # 4xx (403/400/422 等): token 确实无效
        logger.warning("Claim verify token rejected: vault_url=%s, status=%d", vault_url, resp.status_code)
        return {"valid": False}

    except httpx.TimeoutException:
        logger.error("Claim verify timeout: vault_url=%s", vault_url)
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail={"error": "VAULT_UNREACHABLE", "message": "Failed to verify claim with vault"},
        )
    except httpx.ConnectError:
        logger.error("Claim verify connection failed: vault_url=%s", vault_url)
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail={"error": "VAULT_UNREACHABLE", "message": "Failed to verify claim with vault"},
        )


def _sort_endpoints_by_priority(endpoints: list[dict]) -> list[dict]:
    """按优先级排序 endpoints（tunnel > lan > loopback）"""
    priority = {"tunnel": 0, "lan": 1, "loopback": 2}
    return sorted(endpoints, key=lambda ep: priority.get(ep.get("type", ""), 99))


@router.get("/vault/binding", response_model=VaultBindingStatusResponse)
async def get_binding_status(user_id: str = Depends(verify_token)):
    """查询当前用户的绑定状态"""
    binding_service = BindingService()
    binding = binding_service.get_user_binding(user_id)

    if binding:
        return VaultBindingStatusResponse(
            bound=True,
            vault_id=binding.get("vault_id"),
            vault_name=binding.get("vault_name"),
            source=binding.get("source"),
            bound_at=binding.get("bound_at"),
        )

    return VaultBindingStatusResponse(bound=False)
