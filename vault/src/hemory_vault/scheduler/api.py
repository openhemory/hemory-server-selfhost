"""Scheduler API routes — client-facing and internal Worker endpoints."""

from __future__ import annotations

import logging
from typing import Any, Optional

from fastapi import APIRouter, Depends, Header, HTTPException, Response, Security
from fastapi.security import APIKeyHeader
from pydantic import BaseModel, Field

from hemory_vault.config import VaultConfig
from hemory_vault.scheduler.models import TaskStatus, TaskSubmitRequest, WorkerRegistration, WorkerHeartbeat
from hemory_vault.scheduler.scheduler import TaskScheduler
from hemory_vault.scheduler.worker_pool import WorkerPool
from hemory_vault.shared.auth_middleware import AuthInfo, verify_jwt_token

logger = logging.getLogger(__name__)

_api_key_header = APIKeyHeader(name="X-Ingest-Secret", auto_error=False)


# --- Response models ---

class TaskResponse(BaseModel):
    task_id: str
    type: str
    status: str
    progress: float = 0.0
    step: str | None = None
    worker_id: str | None = None
    result: dict[str, Any] | None = None
    error: str | None = None
    created_at: str | None = None
    updated_at: str | None = None
    poll_url: str | None = None


class TaskListResponse(BaseModel):
    tasks: list[TaskResponse]
    total: int


class WorkerRegisterResponse(BaseModel):
    registered: bool = True
    heartbeat_interval_s: int = 30


class TaskAssignResponse(BaseModel):
    task_id: str
    type: str
    params: dict[str, Any] = Field(default_factory=dict)


class SchedulerProgressRequest(BaseModel):
    worker_id: str
    progress: float = 0.0
    step: str | None = None


class SchedulerCompleteRequest(BaseModel):
    worker_id: str
    result: dict[str, Any] = Field(default_factory=dict)


class SchedulerFailRequest(BaseModel):
    worker_id: str
    error: str
    retryable: bool = True


# --- Helpers ---

def _task_to_response(task, *, include_poll: bool = False) -> TaskResponse:
    resp = TaskResponse(
        task_id=task.task_id,
        type=task.type,
        status=task.status.value if hasattr(task.status, "value") else task.status,
        progress=task.progress,
        step=task.step,
        worker_id=task.worker_id,
        result=task.result,
        error=task.error,
        created_at=task.created_at.isoformat() if task.created_at else None,
        updated_at=task.updated_at.isoformat() if task.updated_at else None,
    )
    if include_poll and task.status in (TaskStatus.QUEUED, TaskStatus.ASSIGNED, TaskStatus.PROCESSING):
        resp.poll_url = f"/api/tasks/{task.task_id}"
    return resp


def create_scheduler_router(
    scheduler: TaskScheduler,
    pool: WorkerPool,
    config: VaultConfig,
) -> APIRouter:
    router = APIRouter()

    # --- Internal auth dependency ---

    async def verify_internal(
        api_key: Optional[str] = Security(_api_key_header),
    ) -> None:
        if config.ingest_secret is None:
            return
        if not api_key or api_key != config.ingest_secret:
            raise HTTPException(status_code=401, detail="Invalid or missing ingest secret")

    # =============================================
    # Client-Facing API (/api/tasks) — JWT auth
    # =============================================

    @router.post("/api/tasks", status_code=202)
    async def submit_task(
        req: TaskSubmitRequest,
        response: Response,
        auth: AuthInfo = Depends(verify_jwt_token),
    ) -> TaskResponse:
        try:
            task = await scheduler.submit_task(req, auth.user_id)
        except ValueError as e:
            raise HTTPException(status_code=422, detail=str(e))
        except PermissionError as e:
            raise HTTPException(status_code=429, detail=str(e))

        if task.status == TaskStatus.COMPLETED:
            response.status_code = 200
        return _task_to_response(task, include_poll=True)

    @router.get("/api/tasks/{task_id}")
    async def get_task(
        task_id: str,
        auth: AuthInfo = Depends(verify_jwt_token),
    ) -> TaskResponse:
        task = await scheduler.get_task(task_id)
        if task is None:
            raise HTTPException(status_code=404, detail="Task not found")
        if task.user_id != auth.user_id:
            raise HTTPException(status_code=403, detail="Access denied")
        return _task_to_response(task)

    @router.get("/api/tasks")
    async def list_tasks(
        status: Optional[str] = None,
        limit: int = 20,
        offset: int = 0,
        auth: AuthInfo = Depends(verify_jwt_token),
    ) -> TaskListResponse:
        tasks, total = await scheduler.list_tasks(
            auth.user_id, status=status, limit=limit, offset=offset,
        )
        return TaskListResponse(
            tasks=[_task_to_response(t) for t in tasks],
            total=total,
        )

    @router.post("/api/tasks/{task_id}/cancel")
    async def cancel_task(
        task_id: str,
        auth: AuthInfo = Depends(verify_jwt_token),
    ) -> TaskResponse:
        try:
            await scheduler.cancel_task(task_id, auth.user_id)
        except LookupError as e:
            raise HTTPException(status_code=404, detail=str(e))
        except PermissionError as e:
            raise HTTPException(status_code=403, detail=str(e))
        except ValueError as e:
            raise HTTPException(status_code=409, detail=str(e))

        task = await scheduler.get_task(task_id)
        return _task_to_response(task)

    # =============================================
    # Internal Worker API — shared-secret auth
    # =============================================

    @router.post("/internal/workers/register")
    async def register_worker(
        reg: WorkerRegistration,
        _: None = Depends(verify_internal),
    ) -> WorkerRegisterResponse:
        from hemory_vault.scheduler.profiles import TASK_TYPE_REGISTRY, PROFILE_RANK
        if reg.resource_profile not in PROFILE_RANK:
            raise HTTPException(
                status_code=422,
                detail=f"Unknown resource_profile: {reg.resource_profile}",
            )
        for cap in reg.capabilities:
            if cap not in TASK_TYPE_REGISTRY:
                raise HTTPException(
                    status_code=422,
                    detail=f"Unknown capability: {cap}",
                )
        pool.register(reg)
        return WorkerRegisterResponse(
            heartbeat_interval_s=config.worker_heartbeat_timeout_s // 2,
        )

    @router.post("/internal/workers/{worker_id}/heartbeat")
    async def worker_heartbeat(
        worker_id: str,
        hb: WorkerHeartbeat,
        _: None = Depends(verify_internal),
    ) -> dict:
        ok = pool.update_heartbeat(
            worker_id,
            available_slots=hb.available_slots,
            active_tasks=hb.active_tasks,
            memory_usage=hb.memory_usage,
            gpu_usage=hb.gpu_usage,
        )
        if not ok:
            raise HTTPException(status_code=404, detail=f"Worker {worker_id} not registered")
        return {"ok": True}

    @router.get("/internal/tasks/next", status_code=200)
    async def next_task(
        response: Response,
        worker_id: str = "",
        capabilities: str = "",
        _: None = Depends(verify_internal),
    ) -> TaskAssignResponse | None:
        if not worker_id:
            raise HTTPException(status_code=422, detail="worker_id required")
        caps = [c.strip() for c in capabilities.split(",") if c.strip()]
        if not caps:
            raise HTTPException(status_code=422, detail="capabilities required")

        try:
            task = await scheduler.assign_next(worker_id, caps)
        except LookupError as e:
            raise HTTPException(status_code=404, detail=str(e))

        if task is None:
            response.status_code = 204
            return None
        return TaskAssignResponse(
            task_id=task.task_id,
            type=task.type,
            params=task.params,
        )

    @router.post("/internal/tasks/{task_id}/progress")
    async def task_progress(
        task_id: str,
        req: SchedulerProgressRequest,
        _: None = Depends(verify_internal),
    ) -> dict:
        try:
            ok = await scheduler.update_progress(task_id, req.worker_id, req.progress, req.step)
        except PermissionError as e:
            raise HTTPException(status_code=403, detail=str(e))
        if not ok:
            raise HTTPException(status_code=404, detail="Task not found")
        return {"ok": True}

    @router.post("/internal/tasks/{task_id}/complete")
    async def task_complete(
        task_id: str,
        req: SchedulerCompleteRequest,
        _: None = Depends(verify_internal),
    ) -> dict:
        try:
            ok = await scheduler.complete_task(task_id, req.worker_id, req.result)
        except PermissionError as e:
            raise HTTPException(status_code=403, detail=str(e))
        if not ok:
            raise HTTPException(status_code=404, detail="Task not found")
        return {"ok": True}

    @router.post("/internal/tasks/{task_id}/fail")
    async def task_fail(
        task_id: str,
        req: SchedulerFailRequest,
        _: None = Depends(verify_internal),
    ) -> dict:
        try:
            ok = await scheduler.fail_task(task_id, req.worker_id, req.error, req.retryable)
        except PermissionError as e:
            raise HTTPException(status_code=403, detail=str(e))
        if not ok:
            raise HTTPException(status_code=404, detail="Task not found")
        return {"ok": True}

    return router
