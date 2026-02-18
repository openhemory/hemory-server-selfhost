"""
Vault Registry Services — health probing and endpoint resolution
"""
from __future__ import annotations

import asyncio
import logging
from typing import Any

import httpx

from app.shared.redis import RedisService
from app.shared.config import get_config
from app.shared.logger import setup_logger

logger = setup_logger("services.vault")

HEALTH_PROBE_TIMEOUT = 2.0  # seconds


async def probe_endpoint_health(endpoint_url: str) -> bool:
    """Probe a vault endpoint's /health. Returns True if healthy, False otherwise."""
    url = f"{endpoint_url.rstrip('/')}/health"
    logger.debug("Probing vault health: endpoint=%s", endpoint_url)
    try:
        async with httpx.AsyncClient(timeout=HEALTH_PROBE_TIMEOUT) as client:
            resp = await client.get(url)
        if resp.status_code == 200:
            data = resp.json()
            healthy = data.get("status") in ("healthy", "ok")
            logger.info(
                "Vault health check: endpoint=%s, healthy=%s, status=%d, response=%s",
                endpoint_url, healthy, resp.status_code, data,
            )
            return healthy
        logger.warning(
            "Vault health check failed: endpoint=%s, status=%d, response=%s",
            endpoint_url, resp.status_code, resp.text[:200],
        )
        return False
    except httpx.TimeoutException:
        logger.warning("Vault health check timeout: endpoint=%s, timeout=%ss", endpoint_url, HEALTH_PROBE_TIMEOUT)
        return False
    except httpx.ConnectError as exc:
        logger.warning("Vault health check connection failed: endpoint=%s, error=%s", endpoint_url, exc)
        return False
    except Exception as exc:
        logger.error("Vault health check error: endpoint=%s, error=%s", endpoint_url, exc)
        return False


async def get_endpoints_with_health(vault_id: str) -> list[dict[str, Any]]:
    """Get endpoints for a vault with health status attached.

    Reads from Redis registry, checks health cache, triggers async probes
    for uncached endpoints (returns null for those).
    """
    redis_service = RedisService()
    registry = redis_service.get_vault_registry(vault_id)
    if not registry:
        logger.debug("No vault registry found: vault_id=%s", vault_id[:16])
        return []

    endpoints = registry.get("endpoints", [])
    logger.info(
        "Fetching endpoints with health: vault_id=%s, endpoints_count=%d",
        vault_id[:16], len(endpoints),
    )
    result = []

    for ep in endpoints:
        url = ep.get("url", "")
        ep_type = ep.get("type", "unknown")

        # Check cache first
        cached = redis_service.get_vault_health(vault_id, url)
        if cached is not None:
            logger.debug(
                "Health cache hit: vault_id=%s, endpoint=%s, type=%s, healthy=%s",
                vault_id[:16], url, ep_type, cached,
            )
            result.append({"url": url, "type": ep_type, "healthy": cached})
        else:
            # Return null for now, trigger async probe
            logger.debug(
                "Health cache miss, triggering probe: vault_id=%s, endpoint=%s, type=%s",
                vault_id[:16], url, ep_type,
            )
            result.append({"url": url, "type": ep_type, "healthy": None})
            asyncio.create_task(_probe_and_cache(vault_id, url))

    ep_summary = ", ".join(f"{ep['type']}={ep['url']}(healthy={ep['healthy']})" for ep in result)
    logger.info(
        "Endpoints with health: vault_id=%s, endpoints=[%s]",
        vault_id[:16], ep_summary,
    )
    return result


async def _probe_and_cache(vault_id: str, endpoint_url: str) -> None:
    """Probe endpoint health and cache the result."""
    try:
        logger.debug("Starting health probe: vault_id=%s, endpoint=%s", vault_id[:16], endpoint_url)
        healthy = await probe_endpoint_health(endpoint_url)
        redis_service = RedisService()
        redis_service.cache_vault_health(vault_id, endpoint_url, healthy)
        logger.info(
            "Health probe completed and cached: vault_id=%s, endpoint=%s, healthy=%s",
            vault_id[:16], endpoint_url, healthy,
        )
    except Exception as exc:
        logger.error("Health probe failed: vault_id=%s, endpoint=%s, error=%s", vault_id[:16], endpoint_url, exc)


def get_preferred_vault_url() -> tuple[str | None, str]:
    """Get the preferred vault URL from registry.

    Returns (vault_url, fallback_url).
    vault_url is the Router reverse proxy URL for the vault, or None if no vault registered.
    fallback_url is always the config default_vault_url.
    """
    config = get_config()
    fallback = config.default_vault_url
    redis_service = RedisService()

    registries = redis_service.list_vault_registries()
    if not registries:
        logger.debug("No vault registries found, using fallback: %s", fallback)
        return None, fallback

    # Use first registered vault
    registry = registries[0]
    vault_id = registry.get("vault_id", "unknown")
    endpoints = registry.get("endpoints", [])
    if not endpoints:
        logger.warning("Vault registry has no endpoints: vault_id=%s, using fallback", vault_id[:16])
        return None, fallback

    # Return Router reverse proxy URL as the preferred endpoint
    proxy_url = f"{config.router_public_url.rstrip('/')}/vault/{vault_id}"
    
    logger.info(
        "Preferred vault URL (proxy): vault_id=%s, proxy_url=%s, fallback=%s",
        vault_id[:16], proxy_url, fallback,
    )
    return proxy_url, fallback
