"""Post-processing chain orchestration.

Manages the async post-processing pipeline:
  voiceprint matching → summary generation → context generation

Each step is independent — failure in one step does not block subsequent steps.
Status is tracked in-memory per conversation.
"""

from __future__ import annotations

import logging
import sqlite3
from typing import Any, Optional

from hemory_vault.ingest.models import ProcessingStepStatus, StepStatus
from hemory_vault.config import VaultConfig
from hemory_vault.summarize.services import SummarizeEngine
from hemory_vault.voiceprint.services import VoiceprintManager
from hemory_vault.shared.storage.index import connect, get_db_path, update_conversation_status

logger = logging.getLogger(__name__)

# Step names
STEP_VOICEPRINT = "voiceprint"
STEP_SUMMARY = "summary"
STEP_CONTEXT = "context"
STEP_TIMELINE = "timeline"

ALL_STEPS = [STEP_VOICEPRINT, STEP_SUMMARY, STEP_CONTEXT, STEP_TIMELINE]


class ProcessingChain:
    """Manages post-processing chain execution and status tracking."""

    def __init__(
        self,
        config: VaultConfig,
        voiceprint_mgr: VoiceprintManager,
        summarize_engine: SummarizeEngine,
    ) -> None:
        self._config = config
        self._voiceprint_mgr = voiceprint_mgr
        self._summarize_engine = summarize_engine
        # In-memory status tracking: {"user_id:conv_id": {step: StepStatus}}
        self._status: dict[str, dict[str, dict[str, Any]]] = {}

    @staticmethod
    def _key(user_id: str, conv_id: str) -> str:
        """Build a composite status key to isolate per-user data."""
        return f"{user_id}:{conv_id}"

    def get_status(self, user_id: str, conv_id: str) -> Optional[list[ProcessingStepStatus]]:
        """Get the processing status for a conversation.

        Args:
            user_id: User identifier.
            conv_id: Conversation ID.

        Returns:
            List of step statuses, or None if not tracked.
        """
        key = self._key(user_id, conv_id)
        if key not in self._status:
            return None

        steps = []
        for step_name in ALL_STEPS:
            step_info = self._status[key].get(step_name, {})
            steps.append(ProcessingStepStatus(
                step=step_name,
                status=step_info.get("status", "pending"),
                error=step_info.get("error"),
            ))
        return steps

    def get_overall_status(self, user_id: str, conv_id: str) -> str:
        """Get the overall processing status for a conversation.

        Args:
            user_id: User identifier.
            conv_id: Conversation ID.

        Returns:
            Overall status string.
        """
        key = self._key(user_id, conv_id)
        if key not in self._status:
            return "unknown"

        statuses = [
            self._status[key].get(step, {}).get("status", "pending")
            for step in ALL_STEPS
        ]

        if all(s in ("completed", "skipped") for s in statuses):
            return "complete"
        if any(s == "failed" for s in statuses):
            return "partial_failure"
        if any(s == "processing" for s in statuses):
            return "processing"
        return "pending"

    def _set_step_status(
        self,
        user_id: str,
        conv_id: str,
        step: str,
        status: StepStatus,
        error: Optional[str] = None,
    ) -> None:
        """Update the status of a processing step."""
        key = self._key(user_id, conv_id)
        if key not in self._status:
            self._status[key] = {}
        self._status[key][step] = {"status": status, "error": error}

    async def run_chain(self, user_id: str, conv_id: str) -> None:
        """Run the full post-processing chain asynchronously.

        Steps execute in order: voiceprint → summary → context → timeline.
        Each step is independent — failure doesn't block subsequent steps.

        Args:
            user_id: User identifier.
            conv_id: Conversation ID.
        """
        # Initialize status
        for step in ALL_STEPS:
            self._set_step_status(user_id, conv_id, step, "pending")

        db_path = get_db_path(self._config.vault_data_path, user_id)
        conn = connect(db_path)

        try:
            update_conversation_status(conn, conv_id, "processing")
            conn.commit()

            # Step 1: Voiceprint matching
            await self._run_voiceprint(user_id, conv_id, conn)

            # Step 2: Summary generation
            await self._run_summary(user_id, conv_id)

            # Step 3: Context generation
            await self._run_context(user_id, conv_id)

            # Step 4: Timeline enhancement
            await self._run_timeline(user_id, conv_id)

            # Update final status
            overall = self.get_overall_status(user_id, conv_id)
            final_db_status = "complete" if overall == "complete" else "partial_failure"
            update_conversation_status(conn, conv_id, final_db_status)
            conn.commit()

        except Exception as e:
            logger.error(f"Post-processing chain error for {conv_id}: {e}")
            update_conversation_status(conn, conv_id, "error")
            conn.commit()
        finally:
            conn.close()

    async def run_step(self, user_id: str, conv_id: str, step: str) -> None:
        """Run a single post-processing step (for retry).

        Args:
            user_id: User identifier.
            conv_id: Conversation ID.
            step: Step name (voiceprint/summary/context/timeline).

        Raises:
            ValueError: If step name is invalid.
        """
        if step not in ALL_STEPS:
            raise ValueError(f"Invalid step: {step}. Must be one of {ALL_STEPS}")

        db_path = get_db_path(self._config.vault_data_path, user_id)
        conn = connect(db_path)

        try:
            if step == STEP_VOICEPRINT:
                await self._run_voiceprint(user_id, conv_id, conn)
            elif step == STEP_SUMMARY:
                await self._run_summary(user_id, conv_id)
            elif step == STEP_CONTEXT:
                await self._run_context(user_id, conv_id)
            elif step == STEP_TIMELINE:
                await self._run_timeline(user_id, conv_id)
            conn.commit()
        finally:
            conn.close()

    async def _run_voiceprint(
        self,
        user_id: str,
        conv_id: str,
        conn: sqlite3.Connection,
    ) -> None:
        """Execute the voiceprint matching step."""
        if not self._voiceprint_mgr.enabled:
            self._set_step_status(user_id, conv_id, STEP_VOICEPRINT, "skipped")
            logger.info(f"[{conv_id}] Voiceprint matching skipped (disabled)")
            return

        self._set_step_status(user_id, conv_id, STEP_VOICEPRINT, "processing")
        try:
            results = self._voiceprint_mgr.match_speakers(user_id, conv_id, conn)
            self._set_step_status(user_id, conv_id, STEP_VOICEPRINT, "completed")
            logger.info(f"[{conv_id}] Voiceprint matching completed: {len(results)} speakers")
        except Exception as e:
            self._set_step_status(user_id, conv_id, STEP_VOICEPRINT, "failed", str(e))
            logger.error(f"[{conv_id}] Voiceprint matching failed: {e}")

    async def _run_summary(self, user_id: str, conv_id: str) -> None:
        """Execute the summary generation step."""
        if not self._summarize_engine.enabled:
            self._set_step_status(user_id, conv_id, STEP_SUMMARY, "skipped")
            logger.info(f"[{conv_id}] Summary generation skipped (disabled)")
            return

        self._set_step_status(user_id, conv_id, STEP_SUMMARY, "processing")
        try:
            result = await self._summarize_engine.generate_summary(user_id, conv_id)
            if result:
                self._set_step_status(user_id, conv_id, STEP_SUMMARY, "completed")
                logger.info(f"[{conv_id}] Summary generation completed")
            else:
                self._set_step_status(user_id, conv_id, STEP_SUMMARY, "failed", "No result returned")
        except Exception as e:
            self._set_step_status(user_id, conv_id, STEP_SUMMARY, "failed", str(e))
            logger.error(f"[{conv_id}] Summary generation failed: {e}")

    async def _run_context(self, user_id: str, conv_id: str) -> None:
        """Execute the context generation step."""
        if not self._summarize_engine.enabled:
            self._set_step_status(user_id, conv_id, STEP_CONTEXT, "skipped")
            logger.info(f"[{conv_id}] Context generation skipped (disabled)")
            return

        self._set_step_status(user_id, conv_id, STEP_CONTEXT, "processing")
        try:
            result = await self._summarize_engine.generate_context(user_id, conv_id)
            if result:
                self._set_step_status(user_id, conv_id, STEP_CONTEXT, "completed")
                logger.info(f"[{conv_id}] Context generation completed")
            else:
                self._set_step_status(user_id, conv_id, STEP_CONTEXT, "failed", "No result returned")
        except Exception as e:
            self._set_step_status(user_id, conv_id, STEP_CONTEXT, "failed", str(e))
            logger.error(f"[{conv_id}] Context generation failed: {e}")

    async def _run_timeline(self, user_id: str, conv_id: str) -> None:
        """Execute the timeline enhancement step.

        Reads SRT and speakers data to compute enhancement fields,
        then updates the timeline segment.
        """
        self._set_step_status(user_id, conv_id, STEP_TIMELINE, "processing")
        try:
            from hemory_vault.core_data.filesystem import conv_dir_path
            from hemory_vault.shared.storage.local import LocalStorageBackend
            from hemory_vault.timeline.enhancer import (
                compute_effective_duration_from_srt,
                enhance_timeline_segment,
                read_speakers_list,
            )

            backend = LocalStorageBackend(self._config.vault_data_path)

            # Extract base_name from conv_id (conv_YYYYMMDD_HHmmss -> YYYYMMDD_HHmmss)
            base_name = conv_id.replace("conv_", "", 1)

            # Read SRT content
            srt_path = f"{conv_dir_path(user_id, conv_id)}/conv.srt"
            if not backend.exists(srt_path):
                self._set_step_status(user_id, conv_id, STEP_TIMELINE, "skipped")
                logger.info(f"[{conv_id}] Timeline enhancement skipped (no SRT)")
                return

            srt_content = backend.read_text(srt_path)
            effective_duration_ms, silence_ratio = compute_effective_duration_from_srt(srt_content)

            # Read speakers
            speakers = read_speakers_list(backend, user_id, conv_id)

            # Enhance timeline
            result = enhance_timeline_segment(
                backend=backend,
                user_id=user_id,
                base_name=base_name,
                conv_id=conv_id,
                effective_duration_ms=effective_duration_ms,
                silence_ratio=silence_ratio,
                speaker_count=len(speakers),
                speakers=speakers,
            )

            if result:
                self._set_step_status(user_id, conv_id, STEP_TIMELINE, "completed")
                logger.info(f"[{conv_id}] Timeline enhancement completed")
            else:
                self._set_step_status(user_id, conv_id, STEP_TIMELINE, "failed", "Segment not found in timeline")
                logger.warning(f"[{conv_id}] Timeline enhancement failed: segment not found")
        except Exception as e:
            self._set_step_status(user_id, conv_id, STEP_TIMELINE, "failed", str(e))
            logger.error(f"[{conv_id}] Timeline enhancement failed: {e}")
