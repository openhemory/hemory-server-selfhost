"""Session validation — callback to Router to verify session is still active.

Design: fail-closed. When session_validate_enabled=True, any failure to
confirm session validity (misconfiguration, network error, timeout) results
in rejection.  This prevents revoked sessions from writing data during
Router outages.
"""

from __future__ import annotations

import logging
from typing import Optional

import httpx

from hemory_vault.config import VaultConfig

logger = logging.getLogger("hemory_vault.session_validator")


async def validate_session(session_id: Optional[str], config: VaultConfig) -> bool:
    """验证 session 是否仍然有效（回调 Router）。

    Args:
        session_id: Session ID from JWT sid claim (may be None for old tokens)
        config: Vault configuration

    Returns:
        True if session is valid or validation is disabled/skipped
        False if session is invalid, or validation cannot be completed (fail-closed)

    Behavior:
        - If session_validate_enabled=False: return True (skip validation)
        - If session_id is None: return True (old token without sid, skip)
        - If router_service_token not configured: return False (misconfiguration)
        - If Router returns valid=True: return True
        - If Router returns valid=False: return False (session revoked)
        - If Router callback fails/times out: return False (fail-closed)
    """
    # Feature disabled
    if not config.session_validate_enabled:
        return True

    # Old token without sid claim — skip validation
    if session_id is None:
        return True

    # Service token not configured — fail-closed
    if not config.router_service_token:
        logger.error(
            "Session validation enabled but router_service_token not configured; "
            "rejecting request (fail-closed)"
        )
        return False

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
                if not is_valid:
                    logger.warning("Session validation failed: session_id=%s is invalid", session_id[:10])
                return is_valid
            else:
                logger.error(
                    "Session validation callback returned status=%d; "
                    "rejecting request (fail-closed)",
                    response.status_code,
                )
                return False

    except httpx.TimeoutException:
        logger.error("Session validation callback timed out; rejecting request (fail-closed)")
        return False
    except Exception as e:
        logger.error("Session validation callback error: %s; rejecting request (fail-closed)", e)
        return False
