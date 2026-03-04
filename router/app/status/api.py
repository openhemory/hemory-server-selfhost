"""Status aggregation API — GET /status."""

from __future__ import annotations

import asyncio
import logging
import time
from datetime import datetime, timezone
from pathlib import Path

import httpx
from fastapi import APIRouter, Request
from fastapi.responses import HTMLResponse, JSONResponse

from app.shared.config import get_config
from app.status.models import CheckResult, ErrorItem, ServiceStatus, StatusResponse

logger = logging.getLogger(__name__)

router = APIRouter(tags=["Status"])

TEMPLATE_PATH = Path(__file__).parent / "templates" / "status.html"


def _parse_service_response(data: dict, service_name: str) -> ServiceStatus:
    """Parse a service /health JSON response into ServiceStatus."""
    checks = {}
    for name, check_data in data.get("checks", {}).items():
        checks[name] = CheckResult(**check_data) if isinstance(check_data, dict) else CheckResult(status="unhealthy", error="invalid")
    return ServiceStatus(
        status=data.get("status", "unhealthy"),
        service=data.get("service", service_name),
        version=data.get("version"),
        uptime_seconds=data.get("uptime_seconds"),
        timestamp=data.get("timestamp"),
        checks=checks,
    )


async def _fetch_service_health(client: httpx.AsyncClient, url: str, service_name: str, timeout: float) -> ServiceStatus:
    """Fetch health from a remote service."""
    try:
        start = time.monotonic()
        resp = await client.get(url, timeout=timeout)
        latency = (time.monotonic() - start) * 1000
        resp.raise_for_status()
        data = resp.json()
        svc = _parse_service_response(data, service_name)
        if "connectivity" not in svc.checks:
            svc.checks["connectivity"] = CheckResult(
                status="healthy", latency_ms=round(latency, 1)
            )
        return svc
    except httpx.TimeoutException:
        return ServiceStatus(
            status="unhealthy",
            service=service_name,
            checks={"connectivity": CheckResult(status="unhealthy", error=f"timeout ({url})")},
        )
    except httpx.ConnectError:
        return ServiceStatus(
            status="unhealthy",
            service=service_name,
            checks={"connectivity": CheckResult(status="unhealthy", error=f"connection refused ({url})")},
        )
    except Exception as e:
        return ServiceStatus(
            status="unhealthy",
            service=service_name,
            checks={"connectivity": CheckResult(status="unhealthy", error=f"{type(e).__name__} ({url})")},
        )


async def _get_router_health() -> ServiceStatus:
    """Get Router's own health by calling local checker functions."""
    from app.status.checker import ALL_CHECKS, CRITICAL_CHECKS
    from app.main import APP_START_TIME

    checks: dict[str, CheckResult] = {}
    for name, check_fn in ALL_CHECKS.items():
        try:
            checks[name] = await check_fn()
        except Exception as e:
            checks[name] = CheckResult(status="unhealthy", error=str(type(e).__name__))

    # Determine overall status
    has_critical_failure = any(
        checks[n].status == "unhealthy" for n in CRITICAL_CHECKS if n in checks
    )
    has_any_failure = any(c.status == "unhealthy" for c in checks.values())

    if has_critical_failure:
        status = "unhealthy"
    elif has_any_failure:
        status = "degraded"
    else:
        status = "healthy"

    return ServiceStatus(
        status=status,
        service="hemory-router",
        version="2.0.0",
        uptime_seconds=round(time.time() - APP_START_TIME, 1),
        timestamp=datetime.now(timezone.utc).isoformat(),
        checks=checks,
    )


async def _get_vault_url() -> str:
    """Get Vault health URL: try Redis registry first, fallback to config.

    Endpoint priority for local health checks: loopback > lan > tunnel.
    """
    config = get_config()
    try:
        from app.shared.redis import RedisService
        registries = RedisService().list_vault_registries()
        if registries:
            endpoints = registries[0].get("endpoints", [])
            # Prefer loopback > lan > tunnel for status checks
            priority = {"loopback": 0, "lan": 1, "tunnel": 2}
            best_url = None
            best_rank = 999
            for ep in endpoints:
                if not isinstance(ep, dict):
                    continue
                url = ep.get("url", "")
                ep_type = ep.get("type", "tunnel")
                rank = priority.get(ep_type, 99)
                if url and rank < best_rank:
                    best_url = url
                    best_rank = rank
            if best_url:
                return f"{best_url.rstrip('/')}/health"
    except Exception:
        pass
    return config.vault_health_url


def _compute_overall(services: dict[str, ServiceStatus]) -> str:
    """Compute overall status from all services."""
    statuses = [s.status for s in services.values()]
    if any(s == "unhealthy" for s in statuses):
        return "unhealthy"
    if any(s == "degraded" for s in statuses):
        return "degraded"
    return "healthy"


def _collect_errors(services: dict[str, ServiceStatus]) -> list[ErrorItem]:
    """Collect all failed checks into an errors array."""
    errors = []
    for svc_name, svc in services.items():
        for check_name, check in svc.checks.items():
            if check.status == "unhealthy" and check.error:
                errors.append(ErrorItem(service=svc_name, check=check_name, error=check.error))
    return errors


@router.get("/status")
async def status_endpoint(request: Request, format: str | None = None):
    """Aggregated service status dashboard."""
    config = get_config()
    timeout = float(config.status_check_timeout)

    # Parallel fetch all services
    async with httpx.AsyncClient() as client:
        vault_url = await _get_vault_url()
        router_task = _get_router_health()
        vault_task = _fetch_service_health(client, vault_url, "hemory-vault", timeout)
        worker_task = _fetch_service_health(client, config.worker_health_url, "hemory-worker", timeout)

        router_status, vault_status, worker_status = await asyncio.gather(
            router_task, vault_task, worker_task
        )

    services = {
        "router": router_status,
        "vault": vault_status,
        "worker": worker_status,
    }

    response = StatusResponse(
        overall=_compute_overall(services),
        timestamp=datetime.now(timezone.utc).isoformat(),
        services=services,
        errors=_collect_errors(services),
    )

    # Content negotiation
    want_html = False
    if format:
        want_html = format.lower() == "html"
    elif "text/html" in request.headers.get("accept", ""):
        want_html = True

    if want_html:
        template = TEMPLATE_PATH.read_text(encoding="utf-8")
        import json
        # Escape </script> and <!-- sequences to prevent injection when embedding in <script>
        safe_json = (
            json.dumps(response.model_dump(), ensure_ascii=False)
            .replace("<", "\\u003c")
            .replace(">", "\\u003e")
            .replace("&", "\\u0026")
        )
        html = template.replace("{{ data_json }}", safe_json)
        return HTMLResponse(content=html)

    return JSONResponse(content=response.model_dump())
