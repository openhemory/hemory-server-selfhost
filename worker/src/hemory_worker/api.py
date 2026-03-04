"""Worker HTTP API for health checks and task monitoring."""

from __future__ import annotations

import asyncio
import logging
import subprocess
import time
from datetime import datetime, timezone

import httpx
from fastapi import FastAPI
from fastapi.responses import JSONResponse

from hemory_worker import __version__
from hemory_worker.config import load_config

logger = logging.getLogger(__name__)

# Record startup time
_worker_start_time = time.time()


def create_app() -> FastAPI:
    """Create and configure the Worker FastAPI application."""
    config = load_config()

    app = FastAPI(
        title="Hemory Worker",
        description="Distributed audio processing service",
        version=__version__,
    )

    from hemory_worker.processor import TaskProcessor
    from hemory_worker.queue import TaskQueue
    from hemory_worker.task_fetch.fetcher import TaskFetcher

    # Create task processor (no fail_fn — queue handles retry/fail lifecycle)
    processor = TaskProcessor(config)

    # Create task fetcher first (needed for callbacks)
    fetcher = TaskFetcher(config)

    # Create task queue with processor
    async def process_task_wrapper(task):
        """Wrapper to inject complete callback."""
        processor.complete_fn = fetcher.complete_task
        await processor.process_task(task)

    async def on_task_failed_wrapper(task, error):
        """Called only after all retries exhausted — mark failed in Vault.
        
        Retries the fail report up to 3 times to avoid leaving tasks stuck in processing.
        """
        for attempt in range(3):
            success = await fetcher.fail_task(task.task_id, error)
            if success:
                return
            await asyncio.sleep(2 ** attempt)  # 1s, 2s, 4s backoff
        logger.error(f"Failed to report task failure to Vault after 3 attempts: {task.task_id}")

    queue = TaskQueue(
        max_queue_size=config.max_queue_size,
        max_concurrent_tasks=config.max_concurrent_tasks,
        process_fn=process_task_wrapper,
        on_task_failed=on_task_failed_wrapper,
        heartbeat_fn=fetcher.heartbeat_task,
        heartbeat_interval=60,
        release_fn=fetcher.release_task,
    )

    # Inject queue reference into fetcher
    fetcher.task_queue = queue

    @app.on_event("startup")
    async def _startup() -> None:
        # Release tasks owned by this worker from a previous unclean shutdown
        released = await fetcher.release_my_processing_tasks()
        if released > 0:
            logger.info(f"Startup: released {released} stale task(s) from previous run")

        await queue.start()
        await fetcher.start()

    @app.on_event("shutdown")
    async def _shutdown() -> None:
        fetcher.running = False
        if fetcher._task:
            fetcher._task.cancel()
            try:
                await fetcher._task
            except asyncio.CancelledError:
                pass
        await queue.stop()
        await fetcher.client.aclose()
        await processor.close()

    @app.get("/health")
    async def health_check() -> dict:
        """Deep health check with unified format."""
        checks: dict[str, dict] = {}

        # 1. Vault connectivity check (critical)
        try:
            start = time.monotonic()
            async with httpx.AsyncClient(timeout=2.0, trust_env=False) as client:
                resp = await client.get(f"{config.vault_url}/health")
                resp.raise_for_status()
            latency = (time.monotonic() - start) * 1000
            checks["vault_connectivity"] = {
                "status": "healthy",
                "latency_ms": round(latency, 1),
            }
        except Exception as e:
            checks["vault_connectivity"] = {
                "status": "unhealthy",
                "error": str(type(e).__name__),
            }

        # 2. FFmpeg check (non-critical)
        try:
            loop = asyncio.get_event_loop()
            result = await loop.run_in_executor(
                None,
                lambda: subprocess.run(
                    ["ffmpeg", "-version"],
                    capture_output=True,
                    text=True,
                    timeout=5,
                ),
            )
            if result.returncode == 0:
                # Extract version from first line
                first_line = result.stdout.split("\n")[0] if result.stdout else ""
                checks["ffmpeg"] = {
                    "status": "healthy",
                    "details": {"version": first_line.strip()},
                }
            else:
                checks["ffmpeg"] = {
                    "status": "unhealthy",
                    "error": "ffmpeg returned non-zero exit code",
                }
        except FileNotFoundError:
            checks["ffmpeg"] = {
                "status": "unhealthy",
                "error": "ffmpeg not found",
            }
        except Exception as e:
            checks["ffmpeg"] = {
                "status": "unhealthy",
                "error": str(type(e).__name__),
            }

        # Determine overall status
        critical_checks = {"vault_connectivity"}
        has_critical_failure = any(
            checks.get(n, {}).get("status") == "unhealthy" for n in critical_checks
        )
        has_any_failure = any(c.get("status") == "unhealthy" for c in checks.values())

        if has_critical_failure:
            status = "unhealthy"
        elif has_any_failure:
            status = "degraded"
        else:
            status = "healthy"

        return {
            "status": status,
            "service": "hemory-worker",
            "version": __version__,
            "uptime_seconds": round(time.time() - _worker_start_time, 1),
            "timestamp": datetime.now(timezone.utc).isoformat(),
            "checks": checks,
        }

    @app.get("/metrics")
    async def metrics() -> dict:
        """Metrics endpoint for monitoring."""
        return queue.get_metrics()

    @app.get("/tasks/queue")
    async def tasks_queue() -> dict:
        """Get queued tasks information."""
        return {
            "queued_tasks": queue.queue_size,
            "queue": queue.get_queue_info(),
        }

    @app.get("/tasks/current")
    async def tasks_current() -> dict:
        """Get currently processing task information."""
        current = queue.get_current_tasks()
        return {
            "current_task": current[0] if current else None,
            "status": "processing" if current else "idle",
        }

    @app.post("/tasks/{task_id:path}/retry")
    async def retry_task(task_id: str) -> JSONResponse:
        """Request Vault to retry a failed task."""
        try:
            result = await fetcher.retry_task(task_id)
            return JSONResponse(
                content={"status": "retried", "task_id": task_id, "detail": result}
            )
        except httpx.HTTPStatusError as e:
            if e.response.status_code == 404:
                return JSONResponse(
                    status_code=404,
                    content={"error": "task_not_found", "task_id": task_id},
                )
            return JSONResponse(
                status_code=e.response.status_code,
                content={"error": "vault_error", "task_id": task_id, "detail": str(e)},
            )
        except httpx.RequestError:
            return JSONResponse(
                status_code=502,
                content={"error": "vault_unreachable", "task_id": task_id},
            )

    return app
