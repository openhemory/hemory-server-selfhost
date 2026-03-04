"""Selfhost 认证 API — setup / login / refresh / jwks 端点。"""

from __future__ import annotations

import logging
import time
from collections import defaultdict
from typing import Optional

from fastapi import APIRouter, HTTPException, Request, status
from pydantic import BaseModel, ConfigDict, Field

from hemory_vault.auth.admin_store import AdminStore
from hemory_vault.auth.keypair import RSAPublicKey, get_jwks_dict
from hemory_vault.auth.token_service import TokenService

logger = logging.getLogger(__name__)

# 登录限速：IP -> list[timestamp]
_login_attempts: dict[str, list[float]] = defaultdict(list)
_RATE_LIMIT = 5  # 次
_RATE_WINDOW = 60  # 秒


def _check_rate_limit(ip: str) -> None:
    now = time.time()
    attempts = _login_attempts[ip]
    # 清理过期记录
    _login_attempts[ip] = [t for t in attempts if now - t < _RATE_WINDOW]
    if len(_login_attempts[ip]) >= _RATE_LIMIT:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail={"error": "RATE_LIMITED", "message": "请求过于频繁，请稍后重试"},
        )


def _record_attempt(ip: str) -> None:
    _login_attempts[ip].append(time.time())


# --- Request / Response Models ---

class SetupRequest(BaseModel):
    password: str = Field(..., min_length=8)


class LoginRequest(BaseModel):
    username: str = "admin"
    password: str


def _to_camel(s: str) -> str:
    parts = s.split("_")
    return parts[0] + "".join(w.capitalize() for w in parts[1:])


class RefreshRequest(BaseModel):
    refresh_token: str


class TokenResponse(BaseModel):
    model_config = ConfigDict(alias_generator=_to_camel, populate_by_name=True)

    access_token: str
    refresh_token: str
    token_type: str = "bearer"
    expires_in: int
    user_id: str


def create_selfhost_auth_router(
    admin_store: AdminStore,
    token_service: TokenService,
    public_key: RSAPublicKey,
    kid: str,
) -> APIRouter:
    """创建 selfhost 认证路由。"""
    router = APIRouter(prefix="/auth", tags=["Selfhost Auth"])

    @router.post("/setup")
    async def setup_admin(req: SetupRequest):
        """首次设置 admin 密码。"""
        if admin_store.is_initialized():
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail={"error": "ALREADY_INITIALIZED", "message": "Admin 已初始化"},
            )
        info = admin_store.setup_admin(req.password)
        logger.info("Admin 初始化完成")
        return {"ok": True, "user_id": info["user_id"]}

    @router.post("/login", response_model=TokenResponse)
    async def login(req: LoginRequest, request: Request):
        """密码登录，签发 JWT。"""
        client_ip = request.client.host if request.client else "unknown"

        if not admin_store.is_initialized():
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail={"error": "SETUP_REQUIRED", "message": "Vault 尚未初始化，请访问 /admin 完成设置"},
            )

        _check_rate_limit(client_ip)

        user_info = admin_store.verify_password(req.password)
        if user_info is None:
            _record_attempt(client_ip)
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail={"error": "INVALID_CREDENTIALS", "message": "用户名或密码错误"},
            )

        tokens = token_service.issue_tokens(user_info["user_id"])
        logger.info("Admin 登录成功 (ip=%s)", client_ip)
        return TokenResponse(**tokens)

    @router.post("/refresh", response_model=TokenResponse)
    async def refresh(req: RefreshRequest):
        """Refresh token rotation。"""
        result = token_service.refresh_tokens(req.refresh_token)
        if result is None:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail={"error": "INVALID_REFRESH_TOKEN", "message": "无效或已过期的 refresh token"},
            )
        return TokenResponse(**result)

    @router.get("/.well-known/jwks.json")
    async def jwks():
        """返回公钥 JWKS。"""
        return get_jwks_dict(public_key, kid)

    @router.get("/me")
    async def me(request: Request):
        """验证当前 token，返回用户信息。"""
        from hemory_vault.shared.auth_middleware import verify_jwt_token
        auth_header = request.headers.get("Authorization")
        auth_info = await verify_jwt_token(auth_header)
        info = admin_store.get_admin_info()
        return {"user_id": auth_info.user_id, "username": info.get("username") if info else "admin"}

    return router


def create_setup_guard_middleware(admin_store: AdminStore):
    """创建未初始化状态中间件：selfhost 模式下 admin 未设置时，业务 API 返回 503。"""

    async def guard(request: Request, call_next):
        path = request.url.path
        # 允许 /（admin 页面）、/admin、/auth、/health、/docs、/openapi.json 通过
        if path == "/" or path.startswith("/admin") or path.startswith("/auth") or path in ("/health", "/docs", "/openapi.json"):
            return await call_next(request)

        if not admin_store.is_initialized():
            from fastapi.responses import JSONResponse
            return JSONResponse(
                status_code=503,
                content={"error": "SETUP_REQUIRED", "message": "Vault 尚未初始化，请访问 /admin 完成设置"},
            )

        return await call_next(request)

    return guard
