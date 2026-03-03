"""DAG engine — job creation, step readiness, fan-out/fan-in, completion."""

from __future__ import annotations

import json
import logging
import sqlite3
import uuid
from datetime import datetime, timezone
from typing import Any

from hemory_vault.orchestrator import db as jobs_db
from hemory_vault.orchestrator.models import (
    Artifact,
    Job,
    JobStatus,
    JobStep,
    StepStatus,
)
from hemory_vault.orchestrator.profiles import STEP_TYPE_REGISTRY

logger = logging.getLogger(__name__)


# --- DAG templates ---

class DagStepTemplate:
    """A step definition within a DAG template."""

    def __init__(
        self,
        name: str,
        step_type: str,
        depends_on: list[str] | None = None,
        fan_out: bool = False,
        fan_in: bool = False,
        params: dict[str, Any] | None = None,
        trigger_mode: str = "auto",
    ):
        self.name = name
        self.step_type = step_type
        self.depends_on = depends_on or []
        self.fan_out = fan_out
        self.fan_in = fan_in
        self.params = params or {}
        self.trigger_mode = trigger_mode


class DagTemplate:
    """A DAG template defining the step sequence for a job type."""

    def __init__(self, job_type: str, steps: list[DagStepTemplate]):
        self.job_type = job_type
        self.steps = steps


_DAG_REGISTRY: dict[str, DagTemplate] = {}


def register_dag(template: DagTemplate) -> None:
    _DAG_REGISTRY[template.job_type] = template


def get_dag_template(job_type: str) -> DagTemplate | None:
    return _DAG_REGISTRY.get(job_type)


# --- Default DAG templates ---

register_dag(DagTemplate(
    job_type="transcription",
    steps=[
        DagStepTemplate(name="preprocess", step_type="preprocess"),
        DagStepTemplate(
            name="asr_segment", step_type="asr_segment",
            depends_on=["preprocess"], fan_out=True,
        ),
        DagStepTemplate(
            name="merge", step_type="merge",
            depends_on=["asr_segment"], fan_in=True,
        ),
        DagStepTemplate(
            name="voiceprint", step_type="voiceprint",
            depends_on=["preprocess"],
        ),
    ],
))

register_dag(DagTemplate(
    job_type="audio_processing",
    steps=[
        DagStepTemplate(
            name="preprocess_asr", step_type="preprocess_asr",
        ),
        DagStepTemplate(
            name="conversation_segmentation", step_type="conversation_segmentation",
            depends_on=["preprocess_asr"],
        ),
        DagStepTemplate(
            name="professional_asr", step_type="professional_asr",
            depends_on=["conversation_segmentation"],
            fan_out=True,
            trigger_mode="manual",
        ),
        DagStepTemplate(
            name="voiceprint_clustering", step_type="voiceprint_clustering",
            depends_on=["professional_asr"],
            fan_in=True,
        ),
        DagStepTemplate(
            name="voiceprint_matching", step_type="voiceprint_matching",
            depends_on=["voiceprint_clustering"],
        ),
    ],
))


# --- Engine ---

class OrchestratorEngine:
    def __init__(self, conn: sqlite3.Connection):
        self._conn = conn
        self._vault_executor = None  # Set after construction if pi-bridge is available

    def set_vault_executor(self, executor: Any) -> None:
        """Attach VaultStepExecutor for in-process LLM step execution."""
        self._vault_executor = executor

    def create_job_dag(
        self,
        job_type: str,
        user_id: str,
        params: dict[str, Any],
        priority: int = 50,
    ) -> Job:
        """Create a job and its initial DAG steps."""
        template = get_dag_template(job_type)
        if template is None:
            raise ValueError(f"Unknown job type: {job_type}")

        job_id = str(uuid.uuid4())
        now = datetime.now(timezone.utc)

        job = Job(
            job_id=job_id,
            type=job_type,
            user_id=user_id,
            status=JobStatus.PENDING,
            priority=priority,
            params=params,
            created_at=now,
        )
        jobs_db.insert_job(self._conn, job)

        # Create steps from template; map step name → step_id
        name_to_id: dict[str, str] = {}
        steps: list[JobStep] = []

        for tmpl in template.steps:
            step_id = str(uuid.uuid4())
            name_to_id[tmpl.name] = step_id
            dep_ids = [name_to_id[d] for d in tmpl.depends_on if d in name_to_id]
            step_config = STEP_TYPE_REGISTRY.get(tmpl.step_type)

            # Determine initial status based on trigger_mode
            if tmpl.trigger_mode == "manual":
                initial_status = StepStatus.QUEUED_CONDITIONAL
            else:
                initial_status = StepStatus.QUEUED

            step_params = dict(tmpl.params)
            if tmpl.fan_out:
                step_params["_fan_out"] = True
                step_params["_placeholder"] = True
            if tmpl.fan_in:
                step_params["_fan_in"] = True

            steps.append(JobStep(
                step_id=step_id,
                job_id=job_id,
                type=tmpl.step_type,
                name=tmpl.name,
                status=initial_status,
                params=step_params if step_params else None,
                depends_on=dep_ids,
                created_at=now,
                max_retries=step_config.max_retries if step_config else 3,
                trigger_mode=tmpl.trigger_mode,
            ))

        jobs_db.insert_steps_batch(self._conn, steps)

        # Activate steps with no dependencies
        self._activate_ready_steps(job_id)

        return job

    def check_ready_steps(self, job_id: str) -> list[JobStep]:
        """Return steps whose dependencies are all succeeded and are still queued."""
        all_steps = jobs_db.list_steps_by_job(self._conn, job_id)
        succeeded_ids = {s.step_id for s in all_steps if s.status == StepStatus.SUCCEEDED}

        ready = []
        for step in all_steps:
            if step.status not in (StepStatus.QUEUED, StepStatus.QUEUED_CONDITIONAL):
                continue
            # Skip placeholder fan-out steps (they get expanded, not executed directly)
            if step.params and step.params.get("_placeholder"):
                if all(d in succeeded_ids for d in step.depends_on):
                    ready.append(step)
                continue
            # Skip fan-in steps until all shards are done
            if step.params and step.params.get("_fan_in"):
                if not self._fan_in_ready(step, all_steps):
                    continue
            if not step.depends_on or all(d in succeeded_ids for d in step.depends_on):
                ready.append(step)
        return ready

    def trigger_step(self, job_id: str, step_name: str) -> JobStep | None:
        """Trigger a queued_conditional step to become queued.

        Returns the triggered step, or None if not found/already active.
        Raises ValueError if dependencies not met.
        """
        all_steps = jobs_db.list_steps_by_job(self._conn, job_id)
        target = None
        for s in all_steps:
            if s.name == step_name:
                target = s
                break

        if target is None:
            return None

        # Already active or completed — idempotent success
        if target.status in (
            StepStatus.QUEUED, StepStatus.LEASED, StepStatus.RUNNING,
            StepStatus.SUCCEEDED,
        ):
            return target

        if target.status != StepStatus.QUEUED_CONDITIONAL:
            return target

        # Verify dependencies are satisfied
        succeeded_ids = {s.step_id for s in all_steps if s.status == StepStatus.SUCCEEDED}
        if target.depends_on and not all(d in succeeded_ids for d in target.depends_on):
            raise ValueError("Dependency steps not completed")

        # Reopen job if it's in a terminal state
        job = jobs_db.get_job(self._conn, job_id)
        if job and job.status in (JobStatus.SUCCEEDED, JobStatus.FAILED):
            jobs_db.update_job_status(self._conn, job_id, JobStatus.RUNNING)
            logger.info("Job %s reopened: %s → running (step trigger)", job_id, job.status.value)

        jobs_db.update_step_status(self._conn, target.step_id, StepStatus.QUEUED)
        target.status = StepStatus.QUEUED
        logger.info("Step %s triggered: %s → queued", target.step_id, step_name)

        # If this is a fan-out placeholder whose deps are met, attempt expansion
        if target.params and target.params.get("_placeholder") and target.params.get("_fan_out"):
            if not target.depends_on or all(d in succeeded_ids for d in target.depends_on):
                self._try_auto_expand_fan_out(target)

        # Activate downstream steps if needed
        self._activate_ready_steps(job_id)
        return target

    def on_step_complete(self, step_id: str) -> None:
        """Called when a step succeeds. Triggers fan-out expansion and readiness checks."""
        step = jobs_db.get_step(self._conn, step_id)
        if step is None:
            return

        job_id = step.job_id
        all_steps = jobs_db.list_steps_by_job(self._conn, job_id)

        # Check if this step's completion triggers a fan-out placeholder
        for s in all_steps:
            if s.status != StepStatus.QUEUED:
                continue
            if not (s.params and s.params.get("_placeholder") and s.params.get("_fan_out")):
                continue
            if step_id not in s.depends_on:
                continue
            # Check all deps satisfied
            succeeded_ids = {x.step_id for x in all_steps if x.status == StepStatus.SUCCEEDED}
            if all(d in succeeded_ids for d in s.depends_on):
                self._expand_fan_out(s, step)

        # Activate any newly ready steps
        self._activate_ready_steps(job_id)

        # Check job completion
        self._check_job_completion(job_id)

    def on_step_fail(self, step_id: str) -> None:
        """Called when a step fails permanently. Check if job should fail."""
        step = jobs_db.get_step(self._conn, step_id)
        if step is None:
            return
        self._check_job_completion(step.job_id)

    def expand_fan_out_for_step(
        self,
        placeholder_step_id: str,
        shard_count: int,
        shard_params: list[dict[str, Any]] | None = None,
    ) -> list[JobStep]:
        """Explicitly expand a fan-out placeholder into N shard steps."""
        placeholder = jobs_db.get_step(self._conn, placeholder_step_id)
        if placeholder is None:
            raise LookupError(f"Step {placeholder_step_id} not found")

        now = datetime.now(timezone.utc)
        step_config = STEP_TYPE_REGISTRY.get(placeholder.type)
        shards: list[JobStep] = []

        for i in range(shard_count):
            shard_id = str(uuid.uuid4())
            params = {}
            if shard_params and i < len(shard_params):
                params = shard_params[i]
            params["segment_index"] = i

            shards.append(JobStep(
                step_id=shard_id,
                job_id=placeholder.job_id,
                type=placeholder.type,
                name=f"{placeholder.name}_{i}",
                status=StepStatus.QUEUED,
                params=params,
                depends_on=placeholder.depends_on,
                created_at=now,
                max_retries=step_config.max_retries if step_config else 3,
                shard_index=i,
                shard_total=shard_count,
            ))

        jobs_db.insert_steps_batch(self._conn, shards)

        # Mark placeholder as succeeded (it's been expanded)
        jobs_db.update_step_status(
            self._conn, placeholder_step_id, StepStatus.SUCCEEDED,
        )

        # Update fan-in steps to depend on shard IDs instead of placeholder
        all_steps = jobs_db.list_steps_by_job(self._conn, placeholder.job_id)
        for s in all_steps:
            if placeholder_step_id in s.depends_on:
                new_deps = [d for d in s.depends_on if d != placeholder_step_id]
                new_deps.extend(shard.step_id for shard in shards)
                self._conn.execute(
                    "UPDATE job_steps SET depends_on = ? WHERE step_id = ?",
                    (json.dumps(new_deps), s.step_id),
                )
        self._conn.commit()

        logger.info(
            "Fan-out expanded: %s → %d shards for job %s",
            placeholder.name, shard_count, placeholder.job_id,
        )
        return shards

    def compute_job_progress(self, job_id: str) -> float:
        """Compute job progress as succeeded_steps / total_steps.

        Excludes placeholder steps and queued_conditional steps (plus their
        downstream) from the denominator.
        """
        all_steps = jobs_db.list_steps_by_job(self._conn, job_id)
        if not all_steps:
            return 0.0

        conditional_ids = {
            s.step_id for s in all_steps
            if s.status == StepStatus.QUEUED_CONDITIONAL
        }

        # Recursively collect all downstream step IDs blocked by conditionals
        dep_map: dict[str, list[str]] = {s.step_id: s.depends_on for s in all_steps}
        blocked_ids: set[str] = set(conditional_ids)
        changed = True
        while changed:
            changed = False
            for s in all_steps:
                if s.step_id in blocked_ids:
                    continue
                if any(d in blocked_ids for d in s.depends_on):
                    blocked_ids.add(s.step_id)
                    changed = True

        real_steps = [
            s for s in all_steps
            if not (s.params and s.params.get("_placeholder"))
            and s.step_id not in blocked_ids
        ]
        if not real_steps:
            return 1.0 if not conditional_ids else 0.0
        succeeded = sum(1 for s in real_steps if s.status == StepStatus.SUCCEEDED)
        return succeeded / len(real_steps)

    # --- Internal helpers ---

    def _activate_ready_steps(self, job_id: str) -> None:
        """Check and activate steps that are ready to be leased."""
        all_steps = jobs_db.list_steps_by_job(self._conn, job_id)
        succeeded_ids = {s.step_id for s in all_steps if s.status == StepStatus.SUCCEEDED}

        job_started = False
        vault_steps_to_execute: list[str] = []
        skipped_step_ids: list[str] = []
        for step in all_steps:
            if step.status not in (StepStatus.QUEUED, StepStatus.QUEUED_CONDITIONAL):
                if step.status in (StepStatus.LEASED, StepStatus.RUNNING):
                    job_started = True
                continue
            # Skip placeholders — they get expanded, not executed
            if step.params and step.params.get("_placeholder"):
                continue
            # Skip fan-in until all shards done
            if step.params and step.params.get("_fan_in"):
                if not self._fan_in_ready(step, all_steps):
                    continue
            deps_met = not step.depends_on or all(d in succeeded_ids for d in step.depends_on)
            if deps_met:
                if step.trigger_mode == "manual" and step.status == StepStatus.QUEUED_CONDITIONAL:
                    # Manual steps stay as queued_conditional until triggered
                    pass
                else:
                    job_started = True
                    # Check if this is a vault-execution step
                    step_cfg = STEP_TYPE_REGISTRY.get(step.type)
                    if step_cfg and step_cfg.execution == "vault":
                        if self._vault_executor:
                            vault_steps_to_execute.append(step.step_id)
                        else:
                            # Vault executor unavailable — skip step with a
                            # placeholder artifact so downstream fan-out can
                            # still expand.
                            logger.warning(
                                "Vault executor unavailable, skipping step %s (%s) — marking succeeded with placeholder artifact",
                                step.step_id, step.type,
                            )
                            now = datetime.now(timezone.utc)
                            placeholder_art = Artifact(
                                artifact_id=str(uuid.uuid4()),
                                step_id=step.step_id,
                                job_id=job_id,
                                name="vault_skip_placeholder",
                                uri=f"inline://{step.step_id}/skip",
                                content_hash=None,
                                size_bytes=0,
                                created_at=now,
                            )
                            jobs_db.insert_artifact(self._conn, placeholder_art)
                            jobs_db.update_step_status(
                                self._conn, step.step_id, StepStatus.SUCCEEDED,
                                worker_id="vault-skip",
                            )
                            succeeded_ids.add(step.step_id)
                            skipped_step_ids.append(step.step_id)

        # Transition job to RUNNING if any step is ready/active
        job = jobs_db.get_job(self._conn, job_id)
        if job and job.status == JobStatus.PENDING and job_started:
            jobs_db.update_job_status(self._conn, job_id, JobStatus.RUNNING)

        # Trigger DAG advancement for skipped vault steps
        for sid in skipped_step_ids:
            self.on_step_complete(sid)

        # Dispatch vault-side steps (fire-and-forget async tasks)
        if vault_steps_to_execute and self._vault_executor:
            import asyncio
            for step_id in vault_steps_to_execute:
                try:
                    loop = asyncio.get_running_loop()
                    loop.create_task(self._vault_executor.try_execute(step_id))
                except RuntimeError:
                    # No running event loop (e.g., tests) — skip async dispatch
                    logger.debug("No event loop for vault step dispatch: %s", step_id)

    def _fan_in_ready(self, fan_in_step: JobStep, all_steps: list[JobStep]) -> bool:
        """Check if all dependencies (shard steps) of a fan-in step are succeeded."""
        if not fan_in_step.depends_on:
            return True
        succeeded_ids = {s.step_id for s in all_steps if s.status == StepStatus.SUCCEEDED}
        return all(d in succeeded_ids for d in fan_in_step.depends_on)

    def _try_auto_expand_fan_out(self, placeholder: JobStep) -> None:
        """Auto-expand a fan-out placeholder using predecessor artifacts.

        Each predecessor artifact becomes one shard. If no artifacts exist
        the placeholder stays in QUEUED for the client to call the
        explicit /fan-out API instead.
        """
        if not placeholder.depends_on:
            return

        shard_params: list[dict[str, Any]] = []
        for dep_id in placeholder.depends_on:
            arts = jobs_db.get_artifacts_by_step(self._conn, dep_id)
            for a in arts:
                shard_params.append({
                    "input_uri": a.uri,
                    "artifact_name": a.name,
                })

        if not shard_params:
            logger.debug(
                "Fan-out %s: no predecessor artifacts, skipping auto-expand",
                placeholder.step_id,
            )
            return

        self.expand_fan_out_for_step(
            placeholder.step_id,
            shard_count=len(shard_params),
            shard_params=shard_params,
        )

    def _expand_fan_out(self, placeholder: JobStep, completed_step: JobStep) -> None:
        """Auto-expand fan-out on predecessor completion."""
        self._try_auto_expand_fan_out(placeholder)

    def _check_job_completion(self, job_id: str) -> None:
        """Check if job is complete (all steps succeeded) or failed.

        Steps in queued_conditional status (not triggered) are treated as
        optional and do not block job completion. Their downstream steps
        are also excluded from completion checks.
        """
        all_steps = jobs_db.list_steps_by_job(self._conn, job_id)
        if not all_steps:
            return

        job = jobs_db.get_job(self._conn, job_id)
        if job is None or job.status in (JobStatus.SUCCEEDED, JobStatus.FAILED, JobStatus.CANCELED):
            return

        # Exclude placeholders that have been expanded (succeeded)
        # and steps blocked behind queued_conditional steps
        conditional_ids = {
            s.step_id for s in all_steps
            if s.status == StepStatus.QUEUED_CONDITIONAL
        }

        def _is_blocked_by_conditional(step: JobStep) -> bool:
            """Check if step is blocked (directly or transitively) by a conditional step."""
            if step.step_id in conditional_ids:
                return True
            if not step.depends_on:
                return False
            for dep_id in step.depends_on:
                if dep_id in conditional_ids:
                    return True
                dep = next((s for s in all_steps if s.step_id == dep_id), None)
                if dep and _is_blocked_by_conditional(dep):
                    return True
            return False

        real_steps = [
            s for s in all_steps
            if not (s.params and s.params.get("_placeholder") and s.status == StepStatus.SUCCEEDED)
            and not _is_blocked_by_conditional(s)
        ]

        if not real_steps:
            # All steps are conditional/blocked — job is "succeeded" (nothing required to do)
            jobs_db.update_job_status(self._conn, job_id, JobStatus.SUCCEEDED, progress=1.0)
            logger.info("Job %s succeeded (all remaining steps are optional)", job_id)
            return

        statuses = [s.status for s in real_steps]

        if all(s == StepStatus.SUCCEEDED for s in statuses):
            jobs_db.update_job_status(
                self._conn, job_id, JobStatus.SUCCEEDED, progress=1.0,
            )
            logger.info("Job %s succeeded", job_id)
            return

        # Check for permanent failures (failed + no more retries possible)
        failed_steps = [
            s for s in real_steps
            if s.status == StepStatus.FAILED and s.retry_count >= s.max_retries
        ]
        if failed_steps:
            first_error = failed_steps[0].step_id
            jobs_db.update_job_status(
                self._conn, job_id, JobStatus.FAILED,
                error=f"Step {first_error} failed permanently",
            )
            logger.error("Job %s failed: step %s", job_id, first_error)
            return

        # Update progress
        progress = self.compute_job_progress(job_id)
        jobs_db.update_job_status(self._conn, job_id, JobStatus.RUNNING, progress=progress)
