"""Orchestrator API routes — client-facing (/api/jobs) and internal Worker endpoints."""

from __future__ import annotations

import logging
from typing import Any, Optional

from fastapi import APIRouter, Depends, HTTPException, Response, Security
from fastapi.security import APIKeyHeader
from pydantic import BaseModel, Field

from hemory_vault.config import VaultConfig
from hemory_vault.orchestrator.engine import OrchestratorEngine
from hemory_vault.orchestrator.models import (
    JobStatus,
    JobSubmitRequest,
    StepStatus,
    WorkerHeartbeat,
    WorkerRegistration,
)
from hemory_vault.orchestrator.profiles import PROFILE_RANK, STEP_TYPE_REGISTRY
from hemory_vault.orchestrator.scheduler import OrchestratorWorkerPool, StepScheduler
from hemory_vault.shared.auth_middleware import AuthInfo, verify_jwt_token

logger = logging.getLogger(__name__)

_api_key_header = APIKeyHeader(name="X-Ingest-Secret", auto_error=False)

_PRIORITY_MAP: dict[str, int] = {
    "urgent": 0,
    "high": 25,
    "normal": 50,
    "low": 75,
}


# --- Response models ---

class StepResponse(BaseModel):
    step_id: str
    name: str
    type: str
    status: str
    progress: float = 0.0
    shard_index: int | None = None
    shard_total: int | None = None
    trigger_mode: str = "auto"


class JobResponse(BaseModel):
    job_id: str
    type: str
    status: str
    progress: float = 0.0
    current_step: str | None = None
    steps: list[StepResponse] = Field(default_factory=list)
    error: str | None = None
    result_uri: str | None = None
    created_at: str | None = None
    poll_url: str | None = None


class JobListResponse(BaseModel):
    jobs: list[JobResponse]
    total: int


class WorkerRegisterResponse(BaseModel):
    registered: bool = True
    heartbeat_interval_s: int = 30


class HeartbeatResponse(BaseModel):
    ok: bool = True
    cancel_steps: list[str] = Field(default_factory=list)


class StepLeaseResponse(BaseModel):
    step_id: str
    job_id: str
    type: str
    params: dict[str, Any] = Field(default_factory=dict)
    input_artifacts: list[dict[str, Any]] = Field(default_factory=list)


class ProgressRequest(BaseModel):
    worker_id: str
    progress: float = 0.0
    message: str | None = None


class CompleteRequest(BaseModel):
    worker_id: str
    output_artifacts: list[dict[str, Any]] = Field(default_factory=list)


class FailRequest(BaseModel):
    worker_id: str
    error: str
    retryable: bool = True


class FanOutRequest(BaseModel):
    shard_count: int = Field(ge=1)
    shard_params: list[dict[str, Any]] | None = None


# --- Router factory ---

def create_orchestrator_router(
    scheduler: StepScheduler,
    engine: OrchestratorEngine,
    pool: OrchestratorWorkerPool,
    config: VaultConfig,
) -> APIRouter:
    router = APIRouter()

    async def verify_internal(
        api_key: Optional[str] = Security(_api_key_header),
    ) -> None:
        if config.ingest_secret is None:
            return
        if not api_key or api_key != config.ingest_secret:
            raise HTTPException(status_code=401, detail="Invalid or missing ingest secret")

    # =============================================
    # Client-Facing API (/api/jobs) — JWT auth
    # =============================================

    @router.post("/api/jobs", status_code=202)
    async def create_job(
        req: JobSubmitRequest,
        auth: AuthInfo = Depends(verify_jwt_token),
    ) -> JobResponse:
        from hemory_vault.orchestrator import db as jobs_db
        active = jobs_db.count_active_jobs_for_user(scheduler._conn, auth.user_id)
        if active >= config.max_jobs_per_user:
            raise HTTPException(
                status_code=429,
                detail=f"User has {active} active jobs (limit: {config.max_jobs_per_user})",
            )

        priority = _PRIORITY_MAP.get(req.priority, 50)
        try:
            job = engine.create_job_dag(req.type, auth.user_id, req.params, priority)
        except ValueError as e:
            raise HTTPException(status_code=422, detail=str(e))

        return _job_to_response(job, scheduler, include_poll=True)

    @router.get("/api/jobs/{job_id}")
    async def get_job(
        job_id: str,
        auth: AuthInfo = Depends(verify_jwt_token),
    ) -> JobResponse:
        job = await scheduler.get_job(job_id)
        if job is None:
            raise HTTPException(status_code=404, detail="Job not found")
        if job.user_id != auth.user_id:
            raise HTTPException(status_code=403, detail="Access denied")
        return _job_to_response(job, scheduler, include_steps=True)

    @router.get("/api/jobs")
    async def list_jobs(
        status: Optional[str] = None,
        limit: int = 20,
        offset: int = 0,
        auth: AuthInfo = Depends(verify_jwt_token),
    ) -> JobListResponse:
        jobs, total = await scheduler.list_jobs(
            auth.user_id, status=status, limit=limit, offset=offset,
        )
        return JobListResponse(
            jobs=[_job_to_response(j, scheduler) for j in jobs],
            total=total,
        )

    @router.post("/api/jobs/{job_id}/cancel")
    async def cancel_job(
        job_id: str,
        auth: AuthInfo = Depends(verify_jwt_token),
    ) -> JobResponse:
        try:
            await scheduler.cancel_job(job_id, auth.user_id)
        except LookupError as e:
            raise HTTPException(status_code=404, detail=str(e))
        except PermissionError as e:
            raise HTTPException(status_code=403, detail=str(e))
        except ValueError as e:
            raise HTTPException(status_code=409, detail=str(e))

        job = await scheduler.get_job(job_id)
        return _job_to_response(job, scheduler)

    @router.post("/api/jobs/{job_id}/trigger-step")
    async def trigger_step(
        job_id: str,
        step: str = "",
        auth: AuthInfo = Depends(verify_jwt_token),
    ) -> dict:
        """Trigger a queued_conditional step to begin execution."""
        if not step:
            raise HTTPException(status_code=422, detail="step query parameter required")

        job = await scheduler.get_job(job_id)
        if job is None:
            raise HTTPException(status_code=404, detail="Job not found")
        if job.user_id != auth.user_id:
            raise HTTPException(status_code=403, detail="Access denied")

        try:
            triggered = engine.trigger_step(job_id, step)
        except ValueError as e:
            raise HTTPException(status_code=409, detail=str(e))

        if triggered is None:
            raise HTTPException(status_code=404, detail=f"Step '{step}' not found in job")

        return {"ok": True, "step_id": triggered.step_id, "status": triggered.status.value}

    # =============================================
    # Internal Worker API — shared-secret auth
    # =============================================

    @router.post("/internal/orchestrator/workers/register")
    async def register_worker(
        reg: WorkerRegistration,
        _: None = Depends(verify_internal),
    ) -> WorkerRegisterResponse:
        if reg.resource_profile not in PROFILE_RANK:
            raise HTTPException(
                status_code=422,
                detail=f"Unknown resource_profile: {reg.resource_profile}",
            )
        for cap in reg.capabilities:
            if cap not in STEP_TYPE_REGISTRY:
                raise HTTPException(
                    status_code=422,
                    detail=f"Unknown capability: {cap}",
                )
        pool.register(reg)
        return WorkerRegisterResponse(
            heartbeat_interval_s=config.worker_heartbeat_timeout_s // 2,
        )

    @router.post("/internal/orchestrator/workers/{worker_id}/heartbeat")
    async def worker_heartbeat(
        worker_id: str,
        hb: WorkerHeartbeat,
        _: None = Depends(verify_internal),
    ) -> HeartbeatResponse:
        ok, cancel_ids = pool.update_heartbeat(
            worker_id,
            available_slots=hb.available_slots,
            active_steps=hb.active_steps,
            memory_usage=hb.memory_usage,
            gpu_usage=hb.gpu_usage,
        )
        if not ok:
            raise HTTPException(status_code=404, detail=f"Worker {worker_id} not registered")
        return HeartbeatResponse(ok=True, cancel_steps=cancel_ids)

    @router.delete("/internal/orchestrator/workers/{worker_id}")
    async def unregister_worker(
        worker_id: str,
        _: None = Depends(verify_internal),
    ) -> dict:
        orphan_steps = pool.unregister(worker_id)
        # Re-queue orphaned steps
        for step_id in orphan_steps:
            from hemory_vault.orchestrator import db as jdb
            step = jdb.get_step(scheduler._conn, step_id)
            if step and step.status in (StepStatus.LEASED, StepStatus.RUNNING):
                if step.retry_count < step.max_retries:
                    jdb.update_step_status(
                        scheduler._conn, step_id, StepStatus.QUEUED,
                        worker_id="", increment_retry=True,
                    )
                    scheduler._release_breaker_for_step(step)
                else:
                    jdb.update_step_status(scheduler._conn, step_id, StepStatus.FAILED)
                    scheduler._release_breaker_for_step(step, failed=True)
                    engine.on_step_fail(step_id)
        return {"ok": True, "orphan_steps_requeued": len(orphan_steps)}

    @router.get("/internal/orchestrator/steps/lease", status_code=200)
    async def lease_step(
        response: Response,
        worker_id: str = "",
        capabilities: str = "",
        _: None = Depends(verify_internal),
    ) -> StepLeaseResponse | None:
        if not worker_id:
            raise HTTPException(status_code=422, detail="worker_id required")
        caps = [c.strip() for c in capabilities.split(",") if c.strip()]
        if not caps:
            raise HTTPException(status_code=422, detail="capabilities required")

        try:
            step = await scheduler.lease_next_step(worker_id, caps)
        except LookupError as e:
            raise HTTPException(status_code=404, detail=str(e))

        if step is None:
            response.status_code = 204
            return None

        # Gather input artifacts from predecessor steps
        input_artifacts = []
        if step.depends_on:
            from hemory_vault.orchestrator import db as jdb
            for dep_id in step.depends_on:
                arts = jdb.get_artifacts_by_step(scheduler._conn, dep_id)
                for a in arts:
                    input_artifacts.append({
                        "name": a.name,
                        "uri": a.uri,
                        "content_hash": a.content_hash,
                    })

        return StepLeaseResponse(
            step_id=step.step_id,
            job_id=step.job_id,
            type=step.type,
            params=step.params or {},
            input_artifacts=input_artifacts,
        )

    @router.post("/internal/orchestrator/steps/{step_id}/progress")
    async def step_progress(
        step_id: str,
        req: ProgressRequest,
        _: None = Depends(verify_internal),
    ) -> dict:
        try:
            ok = await scheduler.update_step_progress(
                step_id, req.worker_id, req.progress, req.message,
            )
        except PermissionError as e:
            raise HTTPException(status_code=403, detail=str(e))
        if not ok:
            raise HTTPException(status_code=404, detail="Step not found")
        return {"ok": True}

    @router.post("/internal/orchestrator/steps/{step_id}/complete")
    async def step_complete(
        step_id: str,
        req: CompleteRequest,
        _: None = Depends(verify_internal),
    ) -> dict:
        try:
            ok = await scheduler.complete_step(
                step_id, req.worker_id, req.output_artifacts,
            )
        except PermissionError as e:
            raise HTTPException(status_code=403, detail=str(e))
        except ValueError as e:
            raise HTTPException(status_code=422, detail=str(e))
        if not ok:
            raise HTTPException(status_code=404, detail="Step not found")
        return {"ok": True}

    @router.post("/internal/orchestrator/steps/{step_id}/fail")
    async def step_fail(
        step_id: str,
        req: FailRequest,
        _: None = Depends(verify_internal),
    ) -> dict:
        try:
            ok = await scheduler.fail_step(
                step_id, req.worker_id, req.error, req.retryable,
            )
        except PermissionError as e:
            raise HTTPException(status_code=403, detail=str(e))
        if not ok:
            raise HTTPException(status_code=404, detail="Step not found")
        return {"ok": True}

    @router.post("/internal/orchestrator/steps/{step_id}/fan-out")
    async def expand_fan_out(
        step_id: str,
        req: FanOutRequest,
        _: None = Depends(verify_internal),
    ) -> dict:
        try:
            shards = engine.expand_fan_out_for_step(
                step_id, req.shard_count, req.shard_params,
            )
        except LookupError as e:
            raise HTTPException(status_code=404, detail=str(e))
        return {
            "ok": True,
            "shard_count": len(shards),
            "shard_step_ids": [s.step_id for s in shards],
        }

    return router


# --- Helpers ---

def _job_to_response(
    job: Any,
    scheduler: StepScheduler,
    *,
    include_poll: bool = False,
    include_steps: bool = False,
) -> JobResponse:
    resp = JobResponse(
        job_id=job.job_id,
        type=job.type,
        status=job.status.value if hasattr(job.status, "value") else job.status,
        progress=job.progress,
        error=job.error,
        result_uri=job.result_uri,
        created_at=job.created_at.isoformat() if job.created_at else None,
    )
    if include_poll and job.status in (JobStatus.PENDING, JobStatus.RUNNING):
        resp.poll_url = f"/api/jobs/{job.job_id}"

    if include_steps:
        from hemory_vault.orchestrator import db as jdb
        steps = jdb.list_steps_by_job(scheduler._conn, job.job_id)
        current = None
        for s in steps:
            resp.steps.append(StepResponse(
                step_id=s.step_id,
                name=s.name,
                type=s.type,
                status=s.status.value,
                progress=s.progress,
                shard_index=s.shard_index,
                shard_total=s.shard_total,
                trigger_mode=s.trigger_mode,
            ))
            if s.status in (StepStatus.LEASED, StepStatus.RUNNING) and current is None:
                current = s.name
        resp.current_step = current

    return resp
