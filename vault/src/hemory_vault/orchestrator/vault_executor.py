"""Vault-side step executor — runs LLM steps in-process via pi-bridge."""

from __future__ import annotations

import asyncio
import json
import logging
import uuid
from datetime import datetime, timezone
from typing import Any

from hemory_vault.orchestrator import db as jobs_db
from hemory_vault.orchestrator.models import (
    Artifact,
    Attempt,
    AttemptStatus,
    StepStatus,
)
from hemory_vault.orchestrator.profiles import STEP_TYPE_REGISTRY

logger = logging.getLogger(__name__)


class VaultStepExecutor:
    """Executes vault-side steps (LLM calls) directly without Worker lease."""

    def __init__(
        self,
        conn: Any,
        engine: Any,
        breakers: Any,
        pi_bridge_url: str,
    ) -> None:
        self._conn = conn
        self._engine = engine
        self._breakers = breakers
        from hemory_vault.llm.client import PiBridgeClient
        self._pi_client = PiBridgeClient(pi_bridge_url)
        self._running_tasks: dict[str, asyncio.Task] = {}

    async def try_execute(self, step_id: str) -> bool:
        """Try to execute a vault-side step. Returns True if execution started."""
        from hemory_vault.orchestrator.profiles import STEP_TYPE_REGISTRY

        step = jobs_db.get_step(self._conn, step_id)
        if step is None:
            return False

        step_cfg = STEP_TYPE_REGISTRY.get(step.type)
        if not step_cfg or step_cfg.execution != "vault":
            return False

        # Acquire circuit breaker
        if step_cfg.provider and not self._breakers.acquire(step_cfg.provider):
            return False

        # Atomic: mark as running only if still queued (prevents duplicate execution)
        acquired = jobs_db.update_step_status(
            self._conn, step_id, StepStatus.RUNNING,
            worker_id="vault",
            expected_status=StepStatus.QUEUED,
        )
        if not acquired:
            if step_cfg.provider:
                self._breakers.release_unused(step_cfg.provider)
            logger.debug("Step %s already claimed, skipping", step_id)
            return False

        # Record attempt
        attempt = Attempt(
            attempt_id=str(uuid.uuid4()),
            step_id=step_id,
            worker_id="vault",
            status=AttemptStatus.RUNNING,
            started_at=datetime.now(timezone.utc),
        )
        jobs_db.insert_attempt(self._conn, attempt)

        # Execute async
        task = asyncio.create_task(self._execute_step(step_id, step.type, step.params or {}))
        self._running_tasks[step_id] = task
        task.add_done_callback(lambda t: self._running_tasks.pop(step_id, None))
        return True

    async def _execute_step(self, step_id: str, step_type: str, params: dict[str, Any]) -> None:
        step_cfg = STEP_TYPE_REGISTRY.get(step_type)
        provider_name = step_cfg.provider if step_cfg else None

        try:
            result = await self._pi_client.complete(
                messages=[{"role": "user", "content": params.get("input", "")}],
                system_prompt=params.get("system_prompt"),
                prompt_id=params.get("prompt_id"),
                provider=params.get("provider"),
                model=params.get("model"),
                temperature=params.get("temperature"),
                max_tokens=params.get("max_tokens"),
            )

            # Build artifacts from LLM result
            step = jobs_db.get_step(self._conn, step_id)
            job_id = step.job_id
            now = datetime.now(timezone.utc)
            artifacts = self._build_artifacts(step_id, job_id, result.content, now)

            # Mark step succeeded (atomic)
            ok = jobs_db.complete_step_atomic(
                self._conn, step_id, job_id,
                "vault", artifacts,
            )

            if provider_name:
                self._breakers.release_success(provider_name)

            if not ok:
                logger.error("Vault-side step %s atomic commit failed, skipping DAG advance", step_id)
                return

            self._engine.on_step_complete(step_id)
            logger.info("Vault-side step %s (%s) completed", step_id, step_type)

        except Exception as exc:
            logger.error("Vault-side step %s (%s) failed: %s", step_id, step_type, exc)

            if provider_name:
                self._breakers.release_failure(provider_name)

            step = jobs_db.get_step(self._conn, step_id)
            if step and step.retry_count < step.max_retries:
                jobs_db.update_step_status(
                    self._conn, step_id, StepStatus.QUEUED,
                    worker_id="", increment_retry=True,
                )
                # Retry is picked up by the periodic sweep in
                # StepScheduler._retry_queued_vault_steps, which handles
                # circuit-breaker OPEN gracefully (just skips until next cycle).
            else:
                jobs_db.update_step_status(self._conn, step_id, StepStatus.FAILED)
                self._engine.on_step_fail(step_id)

    @staticmethod
    def _build_artifacts(
        step_id: str, job_id: str, content: str, now: datetime,
    ) -> list[Artifact]:
        """Parse LLM output into artifacts.

        If the content is a JSON array, each element becomes a separate
        artifact so downstream fan-out can expand one shard per element.
        Otherwise a single artifact is created for the whole output.
        """
        items: list[str] = []
        try:
            parsed = json.loads(content)
            if isinstance(parsed, list) and parsed:
                items = [json.dumps(el, ensure_ascii=False) for el in parsed]
        except (json.JSONDecodeError, TypeError):
            pass

        if not items:
            items = [content]

        artifacts: list[Artifact] = []
        for idx, item in enumerate(items):
            artifacts.append(Artifact(
                artifact_id=str(uuid.uuid4()),
                step_id=step_id,
                job_id=job_id,
                name=f"output_{idx}" if len(items) > 1 else "output",
                uri=f"inline://{step_id}/{idx}",
                content_hash=None,
                size_bytes=len(item.encode("utf-8")),
                created_at=now,
            ))
        return artifacts

    async def stop(self) -> None:
        """Cancel all running vault-side tasks and close client."""
        for task in self._running_tasks.values():
            task.cancel()
        if self._running_tasks:
            await asyncio.gather(*self._running_tasks.values(), return_exceptions=True)
        self._running_tasks.clear()
        await self._pi_client.close()
