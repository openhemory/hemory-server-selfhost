"""Session validation — callback to Router to verify session is still active.

Design: fail-closed. When session_validate_enabled=True, any failure to
confirm session validity (misconfiguration, network error, timeout) results
in rejection.  This prevents revoked sessions from writing data during
Router outages.

Return type is SessionValidationResult so callers can distinguish:
  - VALID: session confirmed active
  - REVOKED: session explicitly revoked (Router returns valid=False)
  - UNAVAILABLE: validation service unreachable / timeout / auth misconfiguration (503 + Retry-After)
  - MISSING_SID: token has no sid claim, rejected (401)
"""

from __future__ import annotations

import logging
from enum import Enum
from typing import NamedTuple, Optional

import httpx

from hemory_vault.config import VaultConfig

logger = logging.getLogger("hemory_vault.session_validator")


class SessionStatus(str, Enum):
    """Session validation outcome."""
    VALID = "valid"
    REVOKED = "revoked"
    UNAVAILABLE = "unavailable"
    MISSING_SID = "missing_sid"


class SessionValidationResult(NamedTuple):
    """Structured result from session validation."""
    status: SessionStatus
    message: str = ""


async def validate_session(
    session_id: Optional[str], config: VaultConfig
) -> SessionValidationResult:
    """验证 session 是否仍然有效（回调 Router）。

    Args:
        session_id: Session ID from JWT sid claim. None indicates token without sid
                   (legacy token or malformed token).
        config: Vault configuration

    Returns:
        SessionValidationResult with status and message.

    Behavior:
        - If session_validate_enabled=False: VALID (skip validation)
        - If session_id is None: MISSING_SID (reject — sid is required when validation enabled)
        - If router_service_token not configured: UNAVAILABLE (misconfiguration)
        - If Router returns valid=True: VALID
        - If Router returns valid=False: REVOKED
        - If Router returns 401/403: UNAVAILABLE (service token misconfiguration — retryable)
        - If Router returns other errors: UNAVAILABLE (transient, retryable)
        - If Router callback fails/times out: UNAVAILABLE (fail-closed, but retryable)
    
    Design rationale:
        When session_validate_enabled=True, we require sid claim to be present.
        This ensures we can validate session status. Old tokens without sid will
        be rejected (fail-closed), forcing clients to re-authenticate and get
        new tokens with sid claim.

        IMPORTANT: Router 401/403 means the *service token* (X-Service-Token)
        is wrong/missing — this is a Vault↔Router configuration error, NOT a
        user session revocation.  We return UNAVAILABLE so the client gets 503
        and retries with back-off, instead of being told "session revoked" and
        halting uploads until the user re-logs in.
    """
    # Feature disabled — skip validation entirely
    if not config.session_validate_enabled:
        return SessionValidationResult(SessionStatus.VALID)

    # Token without sid claim — reject (fail-closed)
    if session_id is None:
        logger.warning("Session validation enabled but token missing sid claim; rejecting")
        return SessionValidationResult(
            SessionStatus.MISSING_SID,
            "Session validation requires sid claim in token",
        )

    # Service token not configured — service unavailable (misconfiguration)
    if not config.router_service_token:
        logger.error(
            "Session validation enabled but router_service_token not configured; "
            "rejecting request (fail-closed)"
        )
        return SessionValidationResult(
            SessionStatus.UNAVAILABLE,
            "Session validation service not configured",
        )

    # Call Router session validate endpoint
    try:
        async with httpx.AsyncClient(timeout=2.0) as client:
            response = await client.post(
                config.router_session_validate_url,
                json={"session_id": session_id},
                headers={"X-Service-Token": config.router_service_token},
            )

            if response.status_code == 200:
                data = response.json()
                is_valid = data.get("valid", False)
                if is_valid:
                    return SessionValidationResult(SessionStatus.VALID)
                else:
                    logger.warning(
                        "Session revoked: session_id=%s", session_id[:10]
                    )
                    return SessionValidationResult(
                        SessionStatus.REVOKED,
                        "Session has been revoked",
                    )
            elif response.status_code in (401, 403):
                # Auth errors (wrong/missing X-Service-Token) are
                # Vault↔Router configuration problems.  The *user's*
                # session status is unknown — we must NOT claim it is
                # REVOKED, or the client will halt uploads and tell the
                # user to re-login for a problem that is entirely
                # server-side.  Return UNAVAILABLE so the client gets
                # 503 + Retry-After and retries with back-off while
                # ops fixes the service token.
                logger.error(
                    "Session validation auth error: status=%d; "
                    "check router_service_token configuration "
                    "(returning UNAVAILABLE — user session status unknown)",
                    response.status_code,
                )
                return SessionValidationResult(
                    SessionStatus.UNAVAILABLE,
                    f"Session validation auth error (HTTP {response.status_code})",
                )
            else:
                logger.error(
                    "Session validation callback returned status=%d; "
                    "treating as unavailable",
                    response.status_code,
                )
                return SessionValidationResult(
                    SessionStatus.UNAVAILABLE,
                    f"Validation service returned HTTP {response.status_code}",
                )

    except httpx.TimeoutException:
        logger.error("Session validation callback timed out; treating as unavailable")
        return SessionValidationResult(
            SessionStatus.UNAVAILABLE,
            "Session validation service timed out",
        )
    except Exception as e:
        logger.error("Session validation callback error: %s; treating as unavailable", e)
        return SessionValidationResult(
            SessionStatus.UNAVAILABLE,
            f"Session validation service error: {e}",
        )
