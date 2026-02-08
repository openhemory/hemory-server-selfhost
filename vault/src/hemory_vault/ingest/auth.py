"""Authentication middleware for ingest API.

Validates requests using a shared secret (ingest_secret).
Returns an authenticated user_id (str) or None for legacy/no-auth modes.
"""

from __future__ import annotations

import logging
from typing import Optional

from fastapi import HTTPException, Security
from fastapi.security import APIKeyHeader

logger = logging.getLogger(__name__)

_api_key_header = APIKeyHeader(name="X-Ingest-Secret", auto_error=False)


def create_auth_dependency(ingest_secret: Optional[str]):
    """Create an authentication dependency for FastAPI.

    If ingest_secret is None, authentication is disabled (all requests pass).
    Returns None as user_id since shared-secret auth cannot identify users.

    Args:
        ingest_secret: Shared secret string, or None to disable auth.

    Returns:
        FastAPI dependency function that returns Optional[str] (always None for legacy auth).
    """

    async def verify_ingest_secret(
        api_key: Optional[str] = Security(_api_key_header),
    ) -> Optional[str]:
        if ingest_secret is None:
            # Auth disabled — log warning for production visibility
            logger.warning("Ingest auth is DISABLED (no ingest_secret configured)")
            return None

        if not api_key or api_key != ingest_secret:
            raise HTTPException(
                status_code=401,
                detail="Invalid or missing ingest secret",
            )

        # Legacy shared-secret auth cannot identify the user
        return None

    return verify_ingest_secret
