"""
Claim API — 生成和验证 claim token
"""
import logging
import secrets

from fastapi import APIRouter, HTTPException, Request, status
from pydantic import BaseModel, Field

from hemory_vault.admin.claim_store import ClaimStore
from hemory_vault.config import load_config

logger = logging.getLogger(__name__)
router = APIRouter(tags=["Claim"])

config = load_config()


# --- Models ---

class ClaimGenerateResponse(BaseModel):
    token: str
    expires_at: int
    vault_name: str
    ttl: int


class ClaimVerifyRequest(BaseModel):
    claim_token: str = Field(..., description="Claim token to verify")


class ClaimVerifyResponse(BaseModel):
    valid: bool
    vault_name: str | None = None


# --- Auth helpers ---

def _verify_admin_basic_auth(request: Request) -> bool:
    """验证 HTTP Basic Auth（admin 密码）"""
    if not config.admin_password:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Admin access is disabled (no admin_password configured)",
        )

    auth = request.headers.get("Authorization", "")
    if not auth.startswith("Basic "):
        return False

    import base64
    try:
        decoded = base64.b64decode(auth[6:]).decode("utf-8")
        username, password = decoded.split(":", 1)
        return username == "admin" and secrets.compare_digest(password, config.admin_password)
    except Exception:
        return False


def _verify_service_token(request: Request) -> bool:
    """验证 X-Service-Token（Router 回调用）"""
    token = request.headers.get("X-Service-Token", "")
    if not config.router_service_token:
        # 未配置 service token 时允许通过（开发环境）
        logger.warning("No router_service_token configured, allowing claim verify without auth")
        return True
    return secrets.compare_digest(token, config.router_service_token)


# --- Endpoints ---

@router.post("/claim/generate", response_model=ClaimGenerateResponse)
async def generate_claim_token(request: Request):
    """生成 claim token（需要 admin Basic Auth）"""
    if not _verify_admin_basic_auth(request):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid admin credentials",
            headers={"WWW-Authenticate": "Basic realm=\"Hemory Vault Admin\""},
        )

    store = ClaimStore()
    result = store.generate_token(
        ttl=config.claim_token_ttl,
        vault_name=config.vault_name,
    )

    logger.info("Claim token generated via API (active=%d)", store.active_count())
    return ClaimGenerateResponse(**result)


@router.post("/claim/verify", response_model=ClaimVerifyResponse)
async def verify_claim_token(body: ClaimVerifyRequest, request: Request):
    """验证并销毁 claim token（Router 回调，需要 X-Service-Token）"""
    if not _verify_service_token(request):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid service token",
        )

    store = ClaimStore()
    result = store.verify_and_consume(body.claim_token)

    if result is None:
        return ClaimVerifyResponse(valid=False)

    return ClaimVerifyResponse(valid=True, vault_name=result["vault_name"])
