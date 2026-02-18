"""Vault Authentication Middleware — JWT 验证，提取 user_id 和 session_id."""

from __future__ import annotations

import logging
from typing import NamedTuple, Optional

import jwt as pyjwt
from fastapi import HTTPException, Header, status

from hemory_vault.shared.jwt_verifier import (
    JWKSFetchError,
    KeyNotFoundError,
    get_jwt_verifier,
)

logger = logging.getLogger("hemory_vault.auth")


class AuthInfo(NamedTuple):
    """认证信息：user_id + 可选的 session_id"""
    user_id: str
    session_id: Optional[str] = None


async def verify_jwt_token(
    authorization: Optional[str] = Header(None),
) -> AuthInfo:
    """FastAPI 依赖：验证 Bearer JWT token 并返回 AuthInfo(user_id, session_id)。

    - 使用 RSA 公钥本地验证，不依赖 Redis
    - 验证 iss、aud、exp、签名
    - 从 sid claim 提取 session_id（可选，旧 token 无此字段）
    """
    if not authorization:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={"error": "MISSING_TOKEN", "message": "Missing Authorization header"},
        )

    if not authorization.startswith("Bearer "):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={
                "error": "INVALID_AUTH_HEADER",
                "message": "Authorization header must start with 'Bearer '",
            },
        )

    token = authorization[7:]  # Remove "Bearer " prefix

    try:
        verifier = get_jwt_verifier()
        payload = verifier.verify_token(token)
        user_id = payload.get("sub")

        if not user_id:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail={"error": "INVALID_TOKEN", "message": "Token missing user identity"},
            )

        session_id = payload.get("sid")  # 必填，旧 token 无此字段将被 session_validator 拒绝

        logger.debug("Token verified for user: %s...", user_id[:10])
        return AuthInfo(user_id=user_id, session_id=session_id)

    except pyjwt.ExpiredSignatureError:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={"error": "TOKEN_EXPIRED", "message": "Access token has expired"},
        )
    except pyjwt.InvalidAudienceError:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={"error": "INVALID_AUDIENCE", "message": "Token audience mismatch"},
        )
    except pyjwt.InvalidIssuerError:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={"error": "INVALID_TOKEN", "message": "Token issuer mismatch"},
        )
    except pyjwt.InvalidTokenError:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={"error": "INVALID_TOKEN", "message": "Invalid access token"},
        )
    except KeyNotFoundError:
        logger.warning("JWT kid not found in JWKS key set")
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={"error": "UNKNOWN_KEY", "message": "Token signing key not recognized"},
        )
    except JWKSFetchError as e:
        logger.error("JWKS endpoint unreachable: %s", e)
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "error": "AUTH_UNAVAILABLE",
                "message": "Authentication service temporarily unavailable",
            },
        )
    except RuntimeError as e:
        logger.error("JWT verifier not initialized: %s", e)
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail={"error": "AUTH_CONFIG_ERROR", "message": "Authentication service not configured"},
        )
