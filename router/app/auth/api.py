"""
Auth Domain API - Apple ID 登录 + 会话管理
"""
from fastapi import APIRouter, HTTPException, Depends, Header, status
from typing import Dict, Any, Optional
import time
import asyncio

from app.shared.redis import RedisService
from app.shared.azure_speech import get_azure_speech_service
from app.shared.auth_middleware import verify_token
from app.shared.config import get_config
from app.shared.validators import generate_session_id
from app.shared.logger import setup_logger
from app.shared.jwt_utils import get_jwks, generate_access_token
from app.auth.models import (
    AppleLoginRequest, TokenResponse, RefreshTokenRequest, AuthSessionResponse,
    SessionValidateRequest, SessionValidateResponse,
    CreateSessionRequest, CreateSessionResponse,
    TranscribeStatusResponse, DevLoginRequest,
)
from app.auth.services import get_or_create_user
from app.auth.apple_verifier import get_apple_verifier, AppleServiceError
from app.vault.models import VaultEndpointListResponse, VaultEndpointItem
from app.vault.services import get_endpoints_with_health, get_preferred_vault_url, get_vault_url_for_user
import uuid
import hashlib
import secrets

router = APIRouter(tags=["Authentication"])
redis_service = RedisService()
config = get_config()
logger = setup_logger("api.auth")


# ── JWKS (公钥端点) ──────────────────────────────────────────

@router.get("/auth/.well-known/jwks.json")
async def jwks():
    """
    JWKS 端点：返回 RSA 公钥（JSON Web Key Set 格式）
    
    - 公开端点，无需认证
    - vault/worker 通过此端点获取公钥验证 JWT
    """
    try:
        return get_jwks()
    except Exception as e:
        logger.error(f"Failed to generate JWKS: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Failed to generate JWKS"
        )


# ── Apple Login (JWT) ──────────────────────────────────────────

@router.post("/auth/apple-login", response_model=TokenResponse)
async def apple_login(request: AppleLoginRequest):
    """
    Apple ID 登录
    
    - 验证 Apple identity token
    - 签发 JWT access token + opaque refresh token
    - 创建 auth session
    """
    logger.info("Apple login attempt...")
    
    try:
        # 1. 验证 Apple identity token（login_mock 模式下跳过 Apple 验证）
        if config.login_mock:
            logger.warning("LOGIN_MOCK enabled — skipping Apple identity token verification")
            # 直接解码 JWT payload（不验证签名），提取 sub
            import jwt as pyjwt
            try:
                apple_payload = pyjwt.decode(
                    request.identity_token,
                    options={"verify_signature": False}
                )
            except Exception:
                # token 格式不合法时，生成一个随机用户
                apple_payload = {"sub": f"mock.{secrets.token_hex(8)}"}
            apple_user_id = apple_payload.get("sub") or f"mock.{secrets.token_hex(8)}"
        else:
            verifier = get_apple_verifier()
            apple_payload = await verifier.verify_identity_token(request.identity_token)
            apple_user_id = apple_payload.get("sub")
        
        if not apple_user_id:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail={"error": "INVALID_IDENTITY_TOKEN", "message": "Missing 'sub' in identity token"}
            )
        
        logger.info(f"Identity token verified for Apple User ID: {apple_user_id[:10]}...")
        
        # 2. 白名单检查（如果启用）
        if config.auth_whitelist_enabled:
            whitelist = redis_service.client.smembers("auth:whitelist")
            if apple_user_id not in whitelist:
                logger.warning(f"Apple User ID not in whitelist: {apple_user_id[:10]}...")
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail={"error": "NOT_IN_WHITELIST", "message": "User not authorized"}
                )
        
        # 3. 获取或创建用户
        user = get_or_create_user(
            apple_user_id=apple_user_id,
            email=request.email,
            display_name=request.display_name
        )
        user_id = user["user_id"]
        
    except HTTPException:
        raise
    except ValueError as e:
        # Apple identity token 验证失败 → 401（客户端错误）
        error_msg = str(e).lower()
        if "expired" in error_msg:
            error_code = "IDENTITY_TOKEN_EXPIRED"
        elif "audience" in error_msg or "aud" in error_msg:
            error_code = "INVALID_AUDIENCE"
        elif "issuer" in error_msg:
            error_code = "INVALID_ISSUER"
        else:
            error_code = "INVALID_IDENTITY_TOKEN"
        
        logger.warning(f"Apple identity token verification failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={"error": error_code, "message": str(e)}
        )
    except RuntimeError as e:
        # 服务端配置错误 → 500
        logger.error(f"Server configuration error: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail={"error": "SERVER_CONFIGURATION_ERROR", "message": "Server misconfiguration"}
        )
    except AppleServiceError as e:
        # Apple 服务依赖故障 → 503
        logger.error(f"Apple service unavailable: {e}")
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={"error": "APPLE_SERVICE_UNAVAILABLE", "message": "Apple authentication service temporarily unavailable"}
        )
    except Exception as e:
        logger.error(f"Login failed (Apple verification): {type(e).__name__}: {str(e)}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail={"error": "LOGIN_FAILED", "message": "Internal server error"}
        )
    
    # 4-7. JWT 签名和 session 创建（Apple 验证成功后）
    try:
        # 4. 生成 session_id
        session_id = str(uuid.uuid4())
        
        # 5. 生成 JWT access token（包含 session_id）
        access_token = generate_access_token(user_id, session_id)
        
        # 6. 生成 opaque refresh token
        refresh_token = f"hrt_{secrets.token_urlsafe(48)}"
        refresh_token_hash = hashlib.sha256(refresh_token.encode()).hexdigest()
        
        # 7. 创建 auth session
        redis_service.create_auth_session(
            session_id=session_id,
            user_id=user_id,
            refresh_token_hash=refresh_token_hash,
            vault_endpoint=config.default_vault_url
        )
        
        # 8. 存储 refresh token
        redis_service.store_refresh_token(
            token_hash=refresh_token_hash,
            user_id=user_id,
            session_id=session_id
        )
        
        logger.info(f"Login successful for user: {user_id}")
        
        # Get vault URL for this user (binding-aware)
        vault_url, fallback_url, is_bound = get_vault_url_for_user(user_id)
        # Bound user with offline vault: return None to signal client to pause,
        # never silently redirect to default vault (data isolation)
        vault_endpoint = vault_url if is_bound else (vault_url if vault_url else fallback_url)
        
        logger.info(
            "Login successful: user_id=%s, session_id=%s, vault_endpoint=%s (bound=%s, fallback=%s)",
            user_id[:16], session_id, vault_endpoint, is_bound, fallback_url,
        )
        
        return TokenResponse(
            access_token=access_token,
            refresh_token=refresh_token,
            token_type="Bearer",
            expires_in=config.access_token_ttl,
            user_id=user_id,
            vault_endpoint=vault_endpoint,
            bound=is_bound,
        )
    except Exception as e:
        logger.error(f"Login failed (JWT signing): {type(e).__name__}: {str(e)}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail={"error": "JWT_SIGNING_FAILED", "message": "Failed to generate access token"}
        )


# ── Dev Login (Mock) ──────────────────────────────────────────

@router.post("/auth/dev-login", response_model=TokenResponse)
async def dev_login(request: DevLoginRequest):
    """
    开发模式登录（跳过 Apple 验证）
    
    - 仅在 LOGIN_MOCK=true 时启用
    - 直接生成测试 token，无需 Apple identity token
    - 用于本地开发和测试
    """
    if not config.login_mock:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={"error": "ENDPOINT_DISABLED", "message": "Dev login is disabled"}
        )
    
    logger.warning("Dev login attempt (LOGIN_MOCK enabled)...")
    
    try:
        # 生成或使用提供的测试用户 ID
        if request.user_id:
            # 使用提供的 user_id（模拟已有用户）
            test_apple_user_id = f"dev.{request.user_id}"
        else:
            # 生成随机测试用户
            test_apple_user_id = f"dev.test.{secrets.token_hex(8)}"
        
        logger.info(f"Dev login for test Apple User ID: {test_apple_user_id}")
        
        # 获取或创建用户
        user = get_or_create_user(
            apple_user_id=test_apple_user_id,
            email=request.email or f"{test_apple_user_id}@test.hemory.local",
            display_name=request.display_name or "Test User"
        )
        user_id = user["user_id"]
        
        # 生成 session_id
        session_id = str(uuid.uuid4())
        
        # 生成 JWT access token（包含 session_id）
        access_token = generate_access_token(user_id, session_id)
        
        # 生成 opaque refresh token
        refresh_token = f"hrt_{secrets.token_urlsafe(48)}"
        refresh_token_hash = hashlib.sha256(refresh_token.encode()).hexdigest()
        
        # 创建 auth session
        redis_service.create_auth_session(
            session_id=session_id,
            user_id=user_id,
            refresh_token_hash=refresh_token_hash,
            vault_endpoint=config.default_vault_url
        )
        
        # 存储 refresh token
        redis_service.store_refresh_token(
            token_hash=refresh_token_hash,
            user_id=user_id,
            session_id=session_id
        )
        
        logger.warning(f"Dev login successful for user: {user_id} (LOGIN_MOCK mode)")
        
        # Get vault URL for this user (binding-aware)
        vault_url, fallback_url, is_bound = get_vault_url_for_user(user_id)
        vault_endpoint = vault_url if is_bound else (vault_url if vault_url else fallback_url)
        
        logger.warning(
            "Dev login vault endpoint: user_id=%s, session_id=%s, vault_endpoint=%s (bound=%s, fallback=%s)",
            user_id[:16], session_id, vault_endpoint, is_bound, fallback_url,
        )
        
        return TokenResponse(
            access_token=access_token,
            refresh_token=refresh_token,
            token_type="Bearer",
            expires_in=config.access_token_ttl,
            user_id=user_id,
            vault_endpoint=vault_endpoint,
            bound=is_bound,
        )
        
    except Exception as e:
        logger.error(f"Dev login failed: {type(e).__name__}: {str(e)}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail={"error": "DEV_LOGIN_FAILED", "message": "Internal server error"}
        )


# ── Token Refresh ──────────────────────────────────────────

@router.post("/auth/refresh", response_model=TokenResponse)
async def refresh_token(request: RefreshTokenRequest):
    """
    刷新 Token
    
    - 验证 refresh token
    - 实施 refresh token rotation（旧 token 失效）
    - 签发新的 access token + refresh token
    - 检测 token 重用攻击
    """
    logger.info("Token refresh attempt...")
    
    try:
        # 1. 计算 refresh token hash
        token_hash = hashlib.sha256(request.refresh_token.encode()).hexdigest()
        
        # 2. 原子性检查并标记 token 使用（防止并发双花）
        is_reused = redis_service.atomic_check_and_mark_token_used(token_hash)
        if is_reused:
            logger.warning(f"Refresh token reuse detected: {token_hash[:10]}...")
            # 获取 token 信息以撤销该用户所有 token
            token_data = redis_service.get_refresh_token(token_hash)
            if token_data:
                user_id = token_data.get("user_id")
                if user_id:
                    redis_service.revoke_all_user_tokens(user_id)
                    logger.warning(f"Revoked all tokens for user: {user_id}")
            
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail={"error": "TOKEN_REUSE_DETECTED", "message": "Security violation detected"}
            )
        
        # 3. 验证 refresh token
        token_data = redis_service.get_refresh_token(token_hash)
        if not token_data:
            logger.warning("Refresh token not found or expired")
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail={"error": "INVALID_REFRESH_TOKEN", "message": "Invalid or expired refresh token"}
            )
        
        user_id = token_data.get("user_id")
        session_id = token_data.get("session_id")
        
        # 4. 验证 auth session 是否存在
        session = redis_service.get_auth_session(session_id)
        if not session:
            logger.warning(f"Auth session not found: {session_id}")
            redis_service.delete_refresh_token(token_hash)
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail={"error": "SESSION_NOT_FOUND", "message": "Session expired"}
            )
        
        # 5. 生成新的 access token（保持相同 session_id）
        new_access_token = generate_access_token(user_id, session_id)
        
        # 6. 生成新的 refresh token (rotation)
        new_refresh_token = f"hrt_{secrets.token_urlsafe(48)}"
        new_token_hash = hashlib.sha256(new_refresh_token.encode()).hexdigest()
        
        # 7. 存储新 refresh token
        redis_service.store_refresh_token(
            token_hash=new_token_hash,
            user_id=user_id,
            session_id=session_id
        )
        
        # 8. 更新 session 活跃时间
        redis_service.update_session_activity(session_id)
        
        logger.info(f"Token refreshed for user: {user_id}")
        
        # Get vault URL for this user (binding-aware)
        vault_url, fallback_url, is_bound = get_vault_url_for_user(user_id)
        vault_endpoint = vault_url if is_bound else (vault_url if vault_url else fallback_url)
        
        logger.info(
            "Token refreshed: user_id=%s, session_id=%s, vault_endpoint=%s (bound=%s, fallback=%s)",
            user_id[:16], session_id, vault_endpoint, is_bound, fallback_url,
        )
        
        return TokenResponse(
            access_token=new_access_token,
            refresh_token=new_refresh_token,
            token_type="Bearer",
            expires_in=config.access_token_ttl,
            user_id=user_id,
            vault_endpoint=vault_endpoint,
            bound=is_bound,
        )
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Token refresh failed: {type(e).__name__}: {str(e)}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail={"error": "REFRESH_FAILED", "message": "Internal server error"}
        )


# ── Logout ──────────────────────────────────────────

@router.delete("/auth/logout", status_code=204)
async def logout(user_id: str = Depends(verify_token)):
    """
    登出
    
    - 删除 auth session
    - 删除 refresh token
    - access token 在过期前仍然有效（无黑名单机制）
    """
    logger.info(f"Logout for user: {user_id}")
    
    try:
        # 查找用户的所有 session（简化处理：删除所有）
        redis_service.delete_all_user_sessions(user_id)
        
        # 删除用户的所有 refresh token
        tokens_key = f"user_refresh_tokens:{user_id}"
        token_hashes = redis_service.client.smembers(tokens_key)
        for th in token_hashes:
            redis_service.delete_refresh_token(th)
        
        logger.info(f"User logged out: {user_id}")
        return None
        
    except Exception as e:
        logger.error(f"Logout failed: {type(e).__name__}: {str(e)}")
        # 登出失败也返回 204（幂等操作）
        return None


# ── Auth Session Query ──────────────────────────────────────────

@router.get("/auth/session/vault-endpoint", response_model=VaultEndpointListResponse)
async def get_vault_endpoint(user_id: str = Depends(verify_token)):
    """
    查询当前用户对应的 Vault endpoint 列表
    
    - 需要认证
    - 优先按用户绑定关系查找 Vault
    - 如果无绑定或无注册 Vault，返回空列表 + fallbackUrl
    """
    from app.shared.redis import RedisService
    from app.vault.binding_service import BindingService
    
    logger.info("Vault endpoint query: user_id=%s", user_id[:16])
    
    redis_service = RedisService()
    binding_service = BindingService()
    
    # 优先按用户绑定查找 vault_id
    binding = binding_service.get_user_binding(user_id)
    if binding:
        vault_id = binding.get("vault_id")

        # SaaS 用户（saas-default 是虚拟 ID，不在 registry 中）：
        # 直接返回 default_vault_url 作为唯一 endpoint
        if vault_id == "saas-default":
            logger.info(
                "SaaS user %s bound to saas-default, returning default_vault_url as endpoint",
                user_id[:16],
            )
            return VaultEndpointListResponse(
                vault_id=vault_id,
                endpoints=[VaultEndpointItem(url=config.default_vault_url, type="tunnel", healthy=True)],
                registered_at=None,
                fallback_url=config.default_vault_url,
                bound=True,
            )

        registry = redis_service.get_vault_registry(vault_id)
        if registry:
            registered_at = registry.get("registered_at")
            logger.info(
                "Found bound vault: user_id=%s, vault_id=%s",
                user_id[:16], vault_id[:16] if vault_id else "unknown",
            )
        else:
            logger.warning(
                "User %s bound to vault %s but vault offline, returning fallback",
                user_id[:16], vault_id[:16] if vault_id else "unknown",
            )
            return VaultEndpointListResponse(
                vault_id=vault_id,
                endpoints=[],
                registered_at=None,
                fallback_url=config.default_vault_url,
                bound=True,
            )
    else:
        # 未绑定 — 返回空列表
        logger.info(
            "No vault binding for user, returning fallback: user_id=%s, fallback=%s",
            user_id[:16], config.default_vault_url,
        )
        return VaultEndpointListResponse(
            vault_id=None,
            endpoints=[],
            registered_at=None,
            fallback_url=config.default_vault_url,
        )
    
    # Get endpoints with health status (includes Router proxy URL from registry)
    endpoints_data = await get_endpoints_with_health(vault_id)
    endpoints = [
        VaultEndpointItem(
            url=ep["url"],
            type=ep["type"],
            healthy=ep["healthy"],
        )
        for ep in endpoints_data
    ]
    
    ep_summary = ", ".join(
        f"{ep.type}={ep.url}(healthy={ep.healthy})" for ep in endpoints
    )
    logger.info(
        "Returning vault endpoints: user_id=%s, vault_id=%s, "
        "endpoints_count=%d, endpoints=[%s], fallback=%s",
        user_id[:16], vault_id[:16] if vault_id else "unknown",
        len(endpoints), ep_summary, config.default_vault_url,
    )
    
    return VaultEndpointListResponse(
        vault_id=vault_id,
        endpoints=endpoints,
        registered_at=registered_at,
        fallback_url=config.default_vault_url,
        bound=True,
    )


@router.post("/auth/session/validate", response_model=SessionValidateResponse)
async def validate_session(
    request: SessionValidateRequest,
    x_service_token: Optional[str] = Header(None)
):
    """
    验证 session 是否有效（Vault 内部调用）
    
    - 使用 X-Service-Token 进行服务间认证
    - 查询 Redis 中 session 状态
    """
    # Service token 认证
    if not config.service_token:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={"error": "SERVICE_NOT_CONFIGURED", "message": "Session validation service not configured"}
        )
    
    if not x_service_token:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={"error": "MISSING_SERVICE_TOKEN", "message": "Missing X-Service-Token header"}
        )
    
    if x_service_token != config.service_token:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail={"error": "INVALID_SERVICE_TOKEN", "message": "Invalid service token"}
        )
    
    # 查询 session
    session = redis_service.get_auth_session(request.session_id)
    
    if session:
        return SessionValidateResponse(
            valid=True,
            user_id=session["user_id"]
        )
    else:
        return SessionValidateResponse(
            valid=False,
            user_id=None
        )


@router.get("/auth/session", response_model=AuthSessionResponse)
async def get_auth_session(user_id: str = Depends(verify_token)):
    """
    查询当前 auth session
    
    - 返回 session 信息
    """
    logger.info(f"Get auth session for user: {user_id}")
    
    try:
        # 查找用户的 session（简化：返回第一个）
        sessions_key = f"user_sessions:{user_id}"
        session_ids = redis_service.client.smembers(sessions_key)
        
        if not session_ids:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={"error": "SESSION_NOT_FOUND", "message": "No active session"}
            )
        
        session_id = list(session_ids)[0]
        session = redis_service.get_auth_session(session_id)
        
        if not session:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={"error": "SESSION_NOT_FOUND", "message": "Session expired"}
            )
        
        return AuthSessionResponse(
            user_id=session["user_id"],
            created_at=session["created_at"],
            last_active_at=session["last_active_at"]
        )
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Get session failed: {type(e).__name__}: {str(e)}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail={"error": "GET_SESSION_FAILED", "message": "Internal server error"}
        )


# ── Sessions (Transcription) ─────────────────────────────────────────────────

@router.post("/sessions", response_model=CreateSessionResponse, status_code=201)
async def create_session(request: CreateSessionRequest, user_id: str = Depends(verify_token)):
    """
    创建转录会话
    - duration >= 1500秒 (25分钟) 时启用预览模式
    - 会话 23 小时滑动过期
    """
    logger.info(f"Creating session for user: {user_id[:10]}...")

    session_id = generate_session_id()
    requires_preview = request.duration >= 1500

    session_data = {
        "sessionId": session_id,
        "userId": user_id,
        "duration": request.duration,
        "startTime": request.start_time,
        "requiresPreview": requires_preview,
        "status": "created",
        "createdAt": int(time.time()),
        "metadata": request.metadata,
        "language": request.language,
        "segments": {
            "header": {"uploadStatus": "pending", "transcribeStatus": "pending"},
            "footer": {"uploadStatus": "pending", "transcribeStatus": "pending"},
            "full": {"uploadStatus": "pending", "transcribeStatus": "pending"},
        },
    }

    redis_service.store_session(session_id, session_data)
    logger.info(f"Session {session_id} created, preview: {requires_preview}")

    return CreateSessionResponse(
        session_id=session_id,
        status="created",
        requires_preview=requires_preview,
        expires_at=f"{int(time.time()) + 82800}",
    )


@router.get("/sessions/{session_id}")
async def get_session(session_id: str, user_id: str = Depends(verify_token)):
    """获取会话详情"""
    session = redis_service.get_session(session_id)
    if not session:
        raise HTTPException(status_code=410, detail={"error": "SESSION_NOT_FOUND", "session_id": session_id})

    if session.get("userId") != user_id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="无权访问此会话")

    return session


@router.delete("/sessions/{session_id}", status_code=204)
async def delete_session(session_id: str, user_id: str = Depends(verify_token)):
    """删除会话"""
    session = redis_service.get_session(session_id)
    if not session:
        raise HTTPException(status_code=410, detail={"error": "SESSION_NOT_FOUND"})

    if session.get("userId") != user_id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="无权删除此会话")

    redis_service.delete_session(session_id)
    return None


@router.get(
    "/sessions/{session_id}/transcribe-status/{segment_type}",
    response_model=TranscribeStatusResponse,
)
async def get_transcribe_status(
    session_id: str,
    segment_type: str,
    conversation_hash: str,
    user_id: str = Depends(verify_token),
):
    """查询转录任务状态"""
    session = redis_service.get_session(session_id)
    if not session:
        raise HTTPException(status_code=410, detail={"error": "SESSION_NOT_FOUND"})

    if session.get("userId") != user_id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="无权访问")

    segments = session.get("segments", {})
    segment = segments.get(segment_type, {})
    stored_hash = segment.get("conversationHash")
    final_hash = stored_hash if stored_hash else conversation_hash

    transcribe_job = redis_service.get_transcribe_job(user_id, final_hash, segment_type)
    if not transcribe_job:
        transcribe_job_id = segment.get("transcribeJobId")
        if not transcribe_job_id:
            raise HTTPException(status_code=404, detail="该片段尚未开始转录")
    else:
        transcribe_job_id = transcribe_job.get("transcribeJobId")

    try:
        azure_speech_service = get_azure_speech_service()
        job = await azure_speech_service.get_transcription_status(transcribe_job_id)

        status_value = job.get("TranscriptionJobStatus", "UNKNOWN")
        logger.info(f"Transcription {transcribe_job_id}: {status_value}")

        if status_value == "COMPLETED":
            job_data = redis_service.get_transcribe_job(user_id, final_hash, segment_type)
            already_downloaded = job_data and job_data.get("status") == "completed"

            if not already_downloaded:

                async def download_results():
                    try:
                        output_path = f"{user_id}/{final_hash}/{segment_type}.json"
                        await azure_speech_service.download_and_save_results(
                            transcription_url=transcribe_job_id,
                            output_container=config.azure.storage.transcripts_container,
                            output_blob_path=output_path,
                        )
                        redis_service.update_transcribe_job_status(user_id, final_hash, segment_type, "completed")
                        logger.info(f"Background download completed: {output_path}")
                    except Exception as e:
                        logger.error(f"Background download failed: {e}")
                        redis_service.update_transcribe_job_status(user_id, final_hash, segment_type, "failed")

                asyncio.create_task(download_results())

        progress = {"QUEUED": 0, "IN_PROGRESS": 50, "COMPLETED": 100, "FAILED": 100}.get(status_value, 0)

        return TranscribeStatusResponse(
            session_id=session_id,
            segment_type=segment_type,
            transcribe_job_id=transcribe_job_id,
            status=status_value,
            progress=progress,
            language_code="zh-CN",
            completion_time=job.get("CompletionTime"),
            failure_reason=job.get("FailureReason"),
            transcript_file_uri=job.get("ResultsUrl"),
            media_format="m4a",
        )

    except Exception as e:
        logger.error(f"Failed to get transcribe status: {type(e).__name__}: {str(e)}")
        raise HTTPException(status_code=500, detail=f"查询转写状态失败: {str(e)}")
