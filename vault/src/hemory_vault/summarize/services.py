"""Summary and context generation module.

Calls LLM to generate conversation summaries and session-level hemory.md.
Supports pi-bridge (primary), OpenRouter/custom (legacy fallback), and disabled mode.
"""

from __future__ import annotations

import json
import logging
import sqlite3
from typing import Any, Optional

from hemory_vault.config import VaultConfig
from hemory_vault.core_data.context import read_global_context
from hemory_vault.shared.storage.backend import StorageBackend
from hemory_vault.core_data.filesystem import conv_dir_path, write_session_context, write_summary

logger = logging.getLogger(__name__)

# --- Prompt Templates (legacy fallback, used when pi-bridge unavailable) ---

SUMMARY_SYSTEM_PROMPT = """You are a meeting summarizer. Generate a concise summary in Markdown format.

The summary MUST include:
- Meeting topic / title
- Key discussion points
- Decisions made (if any)
- Action items / TODOs (if any)

Keep the total length under 500 words. Write in the same language as the conversation."""

SUMMARY_USER_TEMPLATE = """Please summarize the following conversation.

## Background Context
{context}

## Conversation Metadata
{meta_info}

## Transcript
{transcript}"""

CONTEXT_SYSTEM_PROMPT = """You are a context extractor. From the conversation transcript and summary, generate a session context file in Markdown format.

The context MUST include:
- Speaker identification results (spk_NN = Name mapping)
- Meeting topic
- Key terms and concepts mentioned
- Related topics or follow-ups

Keep it concise and structured. Write in the same language as the conversation."""

CONTEXT_USER_TEMPLATE = """Generate a session context from the following conversation.

## Summary
{summary}

## Speaker Mapping
{speaker_mapping}

## Transcript
{transcript}"""


class SummarizeEngine:
    """Manages LLM-based summary and context generation."""

    def __init__(
        self,
        backend: StorageBackend,
        config: VaultConfig,
    ) -> None:
        self._backend = backend
        self._config = config
        self._client: Any = None  # Legacy OpenAI client
        self._pi_client: Any = None  # PiBridgeClient

    @property
    def enabled(self) -> bool:
        return self._config.summarize_enabled

    @property
    def _use_pi_bridge(self) -> bool:
        return bool(self._config.pi_bridge_url)

    def _get_pi_client(self) -> Any:
        if self._pi_client is not None:
            return self._pi_client
        from hemory_vault.llm.client import PiBridgeClient
        self._pi_client = PiBridgeClient(self._config.pi_bridge_url)
        return self._pi_client

    def _get_client(self) -> Any:
        if self._client is not None:
            return self._client

        if self._config.llm_provider == "disabled":
            raise RuntimeError("LLM provider is disabled")

        from openai import OpenAI

        if self._config.llm_provider == "openrouter":
            base_url = "https://openrouter.ai/api/v1"
        elif self._config.llm_provider == "custom":
            if not self._config.llm_base_url:
                raise RuntimeError("llm_base_url required for custom provider")
            base_url = self._config.llm_base_url
        else:
            raise RuntimeError(f"Unknown LLM provider: {self._config.llm_provider}")

        if not self._config.llm_api_key:
            raise RuntimeError("llm_api_key is required")

        self._client = OpenAI(
            api_key=self._config.llm_api_key,
            base_url=base_url,
        )
        return self._client

    # --- Summary Generation ---

    async def generate_summary(
        self,
        user_id: str,
        conv_id: str,
    ) -> Optional[str]:
        """Generate a summary for a conversation.

        Reads conv.srt (with speaker names substituted), global hemory.md,
        and meta.json, then calls LLM to produce summary.md.

        Args:
            user_id: User identifier.
            conv_id: Conversation ID.

        Returns:
            Generated summary content, or None if generation failed/disabled.
        """
        if not self.enabled:
            logger.info("Summary generation disabled, skipping")
            return None

        base_path = conv_dir_path(user_id, conv_id)

        # Read SRT
        srt_path = f"{base_path}/conv.srt"
        if not self._backend.exists(srt_path):
            logger.error(f"No conv.srt found for {conv_id}")
            return None
        srt_content = self._backend.read_text(srt_path)

        # Read speakers.json for name substitution
        speakers_path = f"{base_path}/speakers.json"
        speaker_names: dict[str, str] = {}
        if self._backend.exists(speakers_path):
            speakers_data = json.loads(self._backend.read_text(speakers_path))
            for label, info in speakers_data.get("speakers", {}).items():
                if info.get("name"):
                    speaker_names[label] = info["name"]

        # Substitute speaker labels with names in transcript
        transcript = _substitute_speakers(srt_content, speaker_names)

        # Read global context
        context = read_global_context(self._backend, user_id)

        # Read meta.json
        meta_info = ""
        meta_path = f"{base_path}/meta.json"
        if self._backend.exists(meta_path):
            meta = json.loads(self._backend.read_text(meta_path))
            meta_info = json.dumps(meta, indent=2, ensure_ascii=False)

        # Build prompt
        user_message = SUMMARY_USER_TEMPLATE.format(
            context=context or "(No background context available)",
            meta_info=meta_info or "(No metadata available)",
            transcript=transcript,
        )

        # Call LLM
        try:
            summary = await self._call_llm(SUMMARY_SYSTEM_PROMPT, user_message, prompt_id="summarize")
        except Exception as e:
            logger.error(f"LLM call failed for summary generation of {conv_id}: {e}")
            return None

        # Write summary.md
        write_summary(self._backend, user_id, conv_id, summary)
        logger.info(f"Generated summary for {conv_id}")
        return summary

    # --- Context Generation ---

    async def generate_context(
        self,
        user_id: str,
        conv_id: str,
    ) -> Optional[str]:
        """Generate session-level hemory.md for a conversation.

        Should be called after summary generation.

        Args:
            user_id: User identifier.
            conv_id: Conversation ID.

        Returns:
            Generated context content, or None if generation failed/disabled.
        """
        if not self.enabled:
            return None

        base_path = conv_dir_path(user_id, conv_id)

        # Read summary
        summary_path = f"{base_path}/summary.md"
        summary = ""
        if self._backend.exists(summary_path):
            summary = self._backend.read_text(summary_path)

        # Read SRT
        srt_path = f"{base_path}/conv.srt"
        if not self._backend.exists(srt_path):
            return None
        srt_content = self._backend.read_text(srt_path)

        # Read speakers.json
        speakers_path = f"{base_path}/speakers.json"
        speaker_mapping = ""
        speaker_names: dict[str, str] = {}
        if self._backend.exists(speakers_path):
            speakers_data = json.loads(self._backend.read_text(speakers_path))
            lines = []
            for label, info in speakers_data.get("speakers", {}).items():
                name = info.get("name") or "(unknown)"
                vp_id = info.get("voiceprint_id") or "(none)"
                lines.append(f"- {label} = {name} (voiceprint: {vp_id})")
                if info.get("name"):
                    speaker_names[label] = info["name"]
            speaker_mapping = "\n".join(lines)

        transcript = _substitute_speakers(srt_content, speaker_names)

        # Build prompt
        user_message = CONTEXT_USER_TEMPLATE.format(
            summary=summary or "(No summary available)",
            speaker_mapping=speaker_mapping or "(No speaker mapping)",
            transcript=transcript,
        )

        # Call LLM
        try:
            context = await self._call_llm(CONTEXT_SYSTEM_PROMPT, user_message, prompt_id="context")
        except Exception as e:
            logger.error(f"LLM call failed for context generation of {conv_id}: {e}")
            return None

        # Write session hemory.md
        write_session_context(self._backend, user_id, conv_id, context)
        logger.info(f"Generated session context for {conv_id}")
        return context

    # --- Re-generation ---

    async def regenerate_summary(
        self,
        user_id: str,
        conv_id: str,
    ) -> Optional[str]:
        """Re-generate summary for a conversation (overwrites existing).

        Args:
            user_id: User identifier.
            conv_id: Conversation ID.

        Returns:
            New summary content, or None if failed.
        """
        return await self.generate_summary(user_id, conv_id)

    async def batch_regenerate_for_speaker(
        self,
        user_id: str,
        voiceprint_id: str,
        conn: sqlite3.Connection,
    ) -> list[str]:
        """Re-generate summaries for all conversations involving a speaker.

        Useful after a speaker is named — summaries will use the new name.

        Args:
            user_id: User identifier.
            voiceprint_id: Voiceprint ID of the speaker.
            conn: Database connection.

        Returns:
            List of conv_ids that were re-generated.
        """
        # Find all conversations with this speaker
        rows = conn.execute(
            """SELECT DISTINCT conv_id FROM utterances
               WHERE speaker_label = ?""",
            (voiceprint_id,),
        ).fetchall()

        regenerated: list[str] = []
        for row in rows:
            conv_id = row["conv_id"]
            result = await self.generate_summary(user_id, conv_id)
            if result:
                await self.generate_context(user_id, conv_id)
                regenerated.append(conv_id)

        return regenerated

    # --- LLM Call ---

    async def _call_llm(self, system_prompt: str, user_message: str, prompt_id: str | None = None) -> str:
        """Call the LLM via pi-bridge (primary) or legacy OpenAI SDK (fallback)."""
        if self._use_pi_bridge:
            try:
                return await self._call_llm_pi_bridge(system_prompt, user_message, prompt_id)
            except Exception as exc:
                logger.warning("pi-bridge call failed, falling back to legacy: %s", exc)
                if self._config.llm_provider == "disabled":
                    raise

        return await self._call_llm_legacy(system_prompt, user_message)

    async def _call_llm_pi_bridge(self, system_prompt: str, user_message: str, prompt_id: str | None = None) -> str:
        """Call LLM via pi-bridge HTTP service."""
        pi_client = self._get_pi_client()

        kwargs: dict[str, Any] = {}
        if prompt_id:
            kwargs["prompt_id"] = prompt_id
        else:
            kwargs["system_prompt"] = system_prompt

        result = await pi_client.complete(
            messages=[{"role": "user", "content": user_message}],
            temperature=1.0,
            max_tokens=2000,
            **kwargs,
        )
        return result.content

    async def _call_llm_legacy(self, system_prompt: str, user_message: str) -> str:
        """Call the LLM via legacy OpenAI SDK (in thread to avoid blocking)."""
        import asyncio

        def _sync_call():
            client = self._get_client()
            response = client.chat.completions.create(
                model=self._config.llm_model,
                messages=[
                    {"role": "system", "content": system_prompt},
                    {"role": "user", "content": user_message},
                ],
                temperature=1.0,
                max_tokens=2000,
            )
            return response.choices[0].message.content

        return await asyncio.to_thread(_sync_call)


# --- Helpers ---


def _substitute_speakers(srt_content: str, speaker_names: dict[str, str]) -> str:
    """Replace [spk_NN] labels with speaker names in SRT content.

    Args:
        srt_content: Raw SRT content.
        speaker_names: Mapping of spk_NN -> name.

    Returns:
        SRT content with names substituted.
    """
    result = srt_content
    for label, name in speaker_names.items():
        # Replace [spk_NN] with [Name]
        result = result.replace(f"[{label}]", f"[{name}]")
    return result
