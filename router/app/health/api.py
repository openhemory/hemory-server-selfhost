"""
Health Check API — deep dependency checks with unified format.
"""

import time
from datetime import datetime, timezone

from fastapi import APIRouter

from app.main import APP_START_TIME
from app.status.checker import ALL_CHECKS, CRITICAL_CHECKS
from app.status.models import CheckResult

router = APIRouter(tags=["Health"])


@router.get("/health")
async def health_check():
    """深度健康检查：检测所有依赖服务的连通性和延迟。"""
    checks: dict[str, dict] = {}

    for name, check_fn in ALL_CHECKS.items():
        try:
            result: CheckResult = await check_fn()
        except Exception as e:
            result = CheckResult(status="unhealthy", error=str(type(e).__name__))
        checks[name] = result.model_dump(exclude_none=True)

    # Determine overall status
    has_critical_failure = any(
        checks.get(n, {}).get("status") == "unhealthy"
        for n in CRITICAL_CHECKS
    )
    has_any_failure = any(
        c.get("status") == "unhealthy" for c in checks.values()
    )

    if has_critical_failure:
        status = "unhealthy"
    elif has_any_failure:
        status = "degraded"
    else:
        status = "healthy"

    return {
        "status": status,
        "service": "hemory-router",
        "version": "2.0.0",
        "uptime_seconds": round(time.time() - APP_START_TIME, 1),
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "checks": checks,
    }


@router.get("/ready")
async def readiness_check():
    """轻量级就绪检查，不执行深度依赖检查。"""
    return {"status": "ready"}
