"""MCP Authentication — supports both JWT tokens and device API Keys.

JWT: Reuses existing JWT verification (for backward compatibility).
API Key: Verifies against per-user mcp.json via keys module.
"""

from __future__ import annotations

import logging
from typing import Optional

import jwt as pyjwt

from hemory_vault.mcp.keys import KEY_PREFIX, verify_api_key
from hemory_vault.shared.jwt_verifier import (
    JWKSFetchError,
    KeyNotFoundError,
    get_jwt_verifier,
)
from hemory_vault.shared.storage.backend import StorageBackend

logger = logging.getLogger("hemory_vault.mcp.auth")


def authenticate_token(token: str, backend: StorageBackend) -> str:
    """Authenticate a token (JWT or API Key) and return user_id.

    Tries API Key first (if prefix matches), then falls back to JWT.

    Args:
        token: Raw token string (without "Bearer " prefix).
        backend: Storage backend for API Key verification.

    Returns:
        user_id.

    Raises:
        ValueError: If the token is invalid, expired, or revoked.
        RuntimeError: If auth service is unavailable.
    """
    if token.startswith(KEY_PREFIX):
        user_id = verify_api_key(backend, token)
        if not user_id:
            raise ValueError("Invalid or revoked API key")
        logger.debug("MCP API key verified for user: %s...", user_id[:10])
        return user_id

    return extract_user_id_from_token(token)


def extract_user_id_from_token(token: str) -> str:
    """Verify a JWT token and return the user_id (sub claim).

    Args:
        token: Raw JWT token string (without "Bearer " prefix).

    Returns:
        user_id extracted from the token's sub claim.

    Raises:
        ValueError: If the token is invalid, expired, or missing user identity.
        RuntimeError: If the JWT verifier is not initialized.
    """
    try:
        verifier = get_jwt_verifier()
        payload = verifier.verify_token(token)
        user_id = payload.get("sub")

        if not user_id:
            raise ValueError("Token missing user identity (sub claim)")

        logger.debug("MCP JWT verified for user: %s...", user_id[:10])
        return user_id

    except pyjwt.ExpiredSignatureError:
        raise ValueError("Access token has expired")
    except pyjwt.InvalidAudienceError:
        raise ValueError("Token audience mismatch")
    except pyjwt.InvalidIssuerError:
        raise ValueError("Token issuer mismatch")
    except pyjwt.InvalidTokenError:
        raise ValueError("Invalid access token")
    except KeyNotFoundError:
        logger.warning("JWT kid not found in JWKS key set")
        raise ValueError("Token signing key not recognized")
    except JWKSFetchError as e:
        logger.error("JWKS endpoint unreachable: %s", e)
        raise RuntimeError("Authentication service temporarily unavailable")


def extract_bearer_token(authorization: Optional[str]) -> str:
    """Extract the raw token from an Authorization header value.

    Args:
        authorization: The full Authorization header value (e.g. "Bearer eyJ...").

    Returns:
        The raw token string.

    Raises:
        ValueError: If the header is missing or malformed.
    """
    if not authorization:
        raise ValueError("Missing Authorization header")
    if not authorization.startswith("Bearer "):
        raise ValueError("Authorization header must start with 'Bearer '")
    return authorization[7:]
