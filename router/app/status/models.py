"""Status dashboard Pydantic models."""

from __future__ import annotations

from typing import Any

from pydantic import BaseModel


class CheckResult(BaseModel):
    """Single dependency check result."""
    status: str  # "healthy" | "unhealthy"
    latency_ms: float | None = None
    error: str | None = None
    details: dict[str, Any] | None = None


class ServiceStatus(BaseModel):
    """Health status of a single service."""
    status: str  # "healthy" | "degraded" | "unhealthy"
    service: str
    version: str | None = None
    uptime_seconds: float | None = None
    timestamp: str | None = None
    checks: dict[str, CheckResult] = {}


class ErrorItem(BaseModel):
    """A single error entry for the errors summary array."""
    service: str
    check: str
    error: str


class StatusResponse(BaseModel):
    """Aggregated status response from /status."""
    overall: str  # "healthy" | "degraded" | "unhealthy"
    timestamp: str
    services: dict[str, ServiceStatus] = {}
    errors: list[ErrorItem] = []
