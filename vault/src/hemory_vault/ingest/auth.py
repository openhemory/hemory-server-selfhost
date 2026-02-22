"""Authentication middleware for ingest API.

Validates requests using a shared secret (ingest_secret).
Returns an authenticated user_id (str) or None for legacy/no-auth modes.
"""

from __future__ import annotations

import logging
from typing import Optional

from fastapi import HTTPException, Header, Security
from fastapi.security import APIKeyHeader

logger = logging.getLogger(__name__)

_api_key_header = APIKeyHeader(name="X-Ingest-Secret", auto_error=False)


def create_auth_dependency(ingest_secret: Optional[str], *, allow_anonymous: bool = False):
    """Create an authentication dependency for FastAPI.

    Args:
        ingest_secret: Shared secret string, or None.
        allow_anonymous: If True, allow unauthenticated requests when
            ingest_secret is None (legacy dev mode). If False (default),
            reject requests when ingest_secret is not configured (fail-close).

    Returns:
        FastAPI dependency function that returns Optional[str] (always None for shared-secret auth).
    """

    async def verify_ingest_secret(
        api_key: Optional[str] = Security(_api_key_header),
    ) -> Optional[str]:
        if ingest_secret is None:
            if allow_anonymous:
                logger.warning("Ingest auth is DISABLED (no ingest_secret configured)")
                return None
            raise HTTPException(
                status_code=401,
                detail="Service authentication not configured (ingest_secret missing)",
            )

        if not api_key or api_key != ingest_secret:
            raise HTTPException(
                status_code=401,
                detail="Invalid or missing ingest secret",
            )

        return None

    return verify_ingest_secret


def create_dual_auth_dependency(ingest_secret: Optional[str]):
    """Create a dual auth dependency that accepts JWT Bearer OR X-Ingest-Secret.

    Used for endpoints that both end-users (JWT) and Workers (shared-secret)
    need to access, e.g. /ingest/tasks/*.

    Fail-close: when ingest_secret is None, only JWT Bearer auth is accepted.
    X-Ingest-Secret and unauthenticated requests are rejected.

    Priority:
      1. If Authorization header present -> verify as JWT, return AuthInfo
      2. If X-Ingest-Secret header present -> verify shared secret, return None
      3. Neither -> 401

    Args:
        ingest_secret: Shared secret string, or None.

    Returns:
        FastAPI dependency function.
    """
    from hemory_vault.shared.auth_middleware import verify_jwt_token, AuthInfo

    async def verify_dual(
        authorization: Optional[str] = Header(None),
        api_key: Optional[str] = Security(_api_key_header),
    ) -> Optional[str] | AuthInfo:
        # Path 1: JWT Bearer token
        if authorization and authorization.startswith("Bearer "):
            return await verify_jwt_token(authorization=authorization)

        # Path 2: X-Ingest-Secret
        if api_key:
            if ingest_secret is None:
                raise HTTPException(
                    status_code=401,
                    detail="Service authentication not configured (ingest_secret missing)",
                )
            if api_key == ingest_secret:
                return None
            raise HTTPException(
                status_code=401,
                detail="Invalid ingest secret",
            )

        # Path 3: No auth headers at all -> reject
        raise HTTPException(
            status_code=401,
            detail="Missing authentication: provide Authorization Bearer token or X-Ingest-Secret",
        )

    return verify_dual
