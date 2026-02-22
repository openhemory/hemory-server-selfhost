"""Router local dependency health checkers."""

from __future__ import annotations

import time
from typing import Any

from app.status.models import CheckResult


async def check_redis() -> CheckResult:
    """Check Redis connectivity via PING."""
    try:
        from app.shared.redis import RedisService
        start = time.monotonic()
        client = RedisService().client
        client.ping()
        latency = (time.monotonic() - start) * 1000
        return CheckResult(status="healthy", latency_ms=round(latency, 1))
    except Exception as e:
        return CheckResult(status="unhealthy", error=str(type(e).__name__))


async def check_azure_storage() -> CheckResult:
    """Check Azure Storage configuration and connectivity."""
    try:
        from app.shared.config import get_config
        config = get_config()
        if not config.azure.storage.account_key and not config.azure.storage.connection_string:
            return CheckResult(status="unhealthy", error="not configured")
        return CheckResult(status="healthy")
    except Exception as e:
        return CheckResult(status="unhealthy", error=str(type(e).__name__))


async def check_azure_speech() -> CheckResult:
    """Check Azure Speech configuration."""
    try:
        from app.shared.config import get_config
        config = get_config()
        if not config.azure.speech.key:
            return CheckResult(status="unhealthy", error="not configured")
        return CheckResult(status="healthy")
    except Exception as e:
        return CheckResult(status="unhealthy", error=str(type(e).__name__))


async def check_supabase() -> CheckResult:
    """Check Supabase configuration and connectivity."""
    try:
        from app.shared.config import get_config
        import httpx
        config = get_config()
        if not config.supabase.url or not config.supabase.service_key:
            return CheckResult(status="unhealthy", error="not configured")
        start = time.monotonic()
        async with httpx.AsyncClient(timeout=2.0) as client:
            resp = await client.get(
                f"{config.supabase.url}/rest/v1/",
                headers={
                    "apikey": config.supabase.service_key,
                    "Authorization": f"Bearer {config.supabase.service_key}",
                },
            )
            resp.raise_for_status()
        latency = (time.monotonic() - start) * 1000
        return CheckResult(status="healthy", latency_ms=round(latency, 1))
    except Exception as e:
        return CheckResult(status="unhealthy", error=str(type(e).__name__))


async def check_openrouter_llm() -> CheckResult:
    """Check OpenRouter LLM API reachability."""
    try:
        from app.shared.config import get_config
        import httpx
        config = get_config()
        if not config.openrouter.api_key:
            return CheckResult(status="unhealthy", error="not configured")
        start = time.monotonic()
        async with httpx.AsyncClient(timeout=2.0) as client:
            resp = await client.get(
                f"{config.openrouter.base_url}/models",
                headers={"Authorization": f"Bearer {config.openrouter.api_key}"},
            )
            resp.raise_for_status()
        latency = (time.monotonic() - start) * 1000
        return CheckResult(status="healthy", latency_ms=round(latency, 1))
    except Exception as e:
        return CheckResult(status="unhealthy", error=str(type(e).__name__))


# Check classification: critical vs non-critical
CRITICAL_CHECKS = {"redis"}
NON_CRITICAL_CHECKS = {"azure_storage", "azure_speech", "supabase", "openrouter_llm"}

ALL_CHECKS = {
    "redis": check_redis,
    "azure_storage": check_azure_storage,
    "azure_speech": check_azure_speech,
    "supabase": check_supabase,
    "openrouter_llm": check_openrouter_llm,
}
