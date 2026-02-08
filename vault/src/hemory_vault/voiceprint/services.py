"""Voiceprint management module.

Manages voiceprint registration, matching, naming, and registry operations.

NOTE: Actual vector computation and storage is deferred to a separate change.
This module defines the interface and manages the registry + speakers.json
integration. Vector operations are stubbed with clear extension points.
"""

from __future__ import annotations

import json
import logging
import sqlite3
from datetime import datetime, timezone
from typing import Any, Optional

from hemory_vault.config import VaultConfig
from hemory_vault.shared.storage.backend import StorageBackend
from hemory_vault.core_data.filesystem import (
    read_voiceprint_registry,
    update_speaker,
    write_voiceprint_registry,
)
from hemory_vault.shared.storage.index import index_speaker, update_speaker_name

logger = logging.getLogger(__name__)


class VoiceprintManager:
    """Manages voiceprint operations for a user.

    Handles registration, matching, naming, and model lifecycle.
    Vector computation is stubbed — to be implemented in vault-voiceprint-storage change.
    """

    def __init__(
        self,
        backend: StorageBackend,
        config: VaultConfig,
    ) -> None:
        self._backend = backend
        self._config = config
        self._model_loaded = False

    @property
    def enabled(self) -> bool:
        """Whether voiceprint matching is enabled."""
        return self._config.voiceprint_enabled

    @property
    def threshold(self) -> float:
        """Cosine similarity threshold for matching."""
        return self._config.voiceprint_threshold

    @property
    def model_loaded(self) -> bool:
        """Whether the voiceprint model is loaded and ready."""
        return self._model_loaded

    # --- Model Lifecycle ---

    def load_model(self) -> bool:
        """Pre-load the voiceprint inference model.

        Returns:
            True if model loaded successfully, False otherwise.
        """
        if not self.enabled:
            logger.info("Voiceprint matching is disabled, skipping model load")
            return False

        # TODO: Implement actual model loading in vault-voiceprint-storage change
        # - Load model weights (GPU preferred, CPU fallback)
        # - Set self._model_loaded = True on success
        logger.warning(
            "Voiceprint model loading not yet implemented "
            "(pending vault-voiceprint-storage change)"
        )
        self._model_loaded = False
        return False

    def unload_model(self) -> None:
        """Unload the voiceprint model and free resources."""
        self._model_loaded = False

    # --- Registration ---

    def register_voiceprint(
        self,
        user_id: str,
        name: Optional[str] = None,
    ) -> str:
        """Register a new voiceprint in the registry.

        Generates a new voiceprint_id and adds it to registry.json.

        Args:
            user_id: User identifier.
            name: Optional speaker name.

        Returns:
            The generated voiceprint_id (e.g. "vp_001").
        """
        registry = read_voiceprint_registry(self._backend, user_id)

        # Generate next voiceprint_id
        existing_ids = [
            vp["voiceprint_id"] for vp in registry.get("voiceprints", [])
        ]
        next_num = _next_vp_number(existing_ids)
        voiceprint_id = f"vp_{next_num:03d}"

        # Add to registry
        entry = {
            "voiceprint_id": voiceprint_id,
            "name": name,
            "created_at": datetime.now(timezone.utc).isoformat(),
        }
        registry["voiceprints"].append(entry)
        write_voiceprint_registry(self._backend, user_id, registry)

        logger.info(f"Registered voiceprint {voiceprint_id} for user {user_id}")
        return voiceprint_id

    # --- Matching ---

    def match_speakers(
        self,
        user_id: str,
        conv_id: str,
        conn: sqlite3.Connection,
    ) -> dict[str, Optional[str]]:
        """Match speakers in a conversation against registered voiceprints.

        For each spk_NN in the conversation:
        1. Extract audio segment (stub)
        2. Compute voiceprint vector (stub)
        3. Compare against registered voiceprints
        4. If match found: update speakers.json with name + voiceprint_id
        5. If no match: register as new voiceprint

        Args:
            user_id: User identifier.
            conv_id: Conversation ID.
            conn: Database connection for index updates.

        Returns:
            Dict mapping spk_NN label to voiceprint_id (or None if matching disabled).
        """
        if not self.enabled:
            logger.info("Voiceprint matching disabled, skipping")
            return {}

        if not self._model_loaded:
            logger.warning(
                "Voiceprint model not loaded, skipping matching. "
                "Speakers will remain unidentified."
            )
            return {}

        # Read speakers.json to get spk_NN labels
        from hemory_vault.core_data.filesystem import conv_dir_path

        speakers_path = f"{conv_dir_path(user_id, conv_id)}/speakers.json"
        if not self._backend.exists(speakers_path):
            logger.warning(f"No speakers.json found for {conv_id}")
            return {}

        speakers_data = json.loads(self._backend.read_text(speakers_path))
        speakers = speakers_data.get("speakers", {})

        results: dict[str, Optional[str]] = {}
        timestamp = datetime.now(timezone.utc).isoformat()

        for spk_label, spk_info in speakers.items():
            if spk_info.get("voiceprint_id"):
                # Already matched
                results[spk_label] = spk_info["voiceprint_id"]
                continue

            # TODO: Implement actual vector matching in vault-voiceprint-storage change
            # 1. Extract audio segment for this speaker
            # 2. Compute voiceprint vector
            # 3. Compare against all registered voiceprints
            # 4. If similarity > threshold: match; else: register new

            # For now: register as new voiceprint (no matching possible without vectors)
            voiceprint_id = self.register_voiceprint(user_id)
            update_speaker(
                self._backend, user_id, conv_id,
                spk_label, voiceprint_id=voiceprint_id,
            )
            index_speaker(conn, voiceprint_id, name=None, timestamp=timestamp)
            results[spk_label] = voiceprint_id

        conn.commit()
        return results

    # --- Naming ---

    def set_speaker_name(
        self,
        user_id: str,
        voiceprint_id: str,
        name: str,
        conn: sqlite3.Connection,
    ) -> bool:
        """Set a name for a voiceprint.

        Updates both registry.json and index.db speakers table.

        Args:
            user_id: User identifier.
            voiceprint_id: Voiceprint ID to name.
            name: Speaker name.
            conn: Database connection.

        Returns:
            True if voiceprint found and updated, False otherwise.
        """
        # Update registry.json
        registry = read_voiceprint_registry(self._backend, user_id)
        found = False
        for entry in registry.get("voiceprints", []):
            if entry["voiceprint_id"] == voiceprint_id:
                entry["name"] = name
                found = True
                break

        if not found:
            return False

        write_voiceprint_registry(self._backend, user_id, registry)

        # Update index.db
        update_speaker_name(conn, voiceprint_id, name)
        conn.commit()

        logger.info(f"Named voiceprint {voiceprint_id} as '{name}'")
        return True

    # --- Queries ---

    def list_voiceprints(self, user_id: str) -> list[dict[str, Any]]:
        """List all registered voiceprints for a user.

        Args:
            user_id: User identifier.

        Returns:
            List of voiceprint entries from registry.json.
        """
        registry = read_voiceprint_registry(self._backend, user_id)
        return registry.get("voiceprints", [])

    def get_voiceprint(self, user_id: str, voiceprint_id: str) -> Optional[dict[str, Any]]:
        """Get a specific voiceprint entry.

        Args:
            user_id: User identifier.
            voiceprint_id: Voiceprint ID.

        Returns:
            Voiceprint entry dict or None.
        """
        registry = read_voiceprint_registry(self._backend, user_id)
        for entry in registry.get("voiceprints", []):
            if entry["voiceprint_id"] == voiceprint_id:
                return entry
        return None


# --- Helpers ---


def _next_vp_number(existing_ids: list[str]) -> int:
    """Calculate the next voiceprint number.

    Args:
        existing_ids: List of existing voiceprint_ids (e.g. ["vp_001", "vp_002"]).

    Returns:
        Next number (e.g. 3).
    """
    max_num = 0
    for vp_id in existing_ids:
        try:
            num = int(vp_id.split("_")[1])
            max_num = max(max_num, num)
        except (IndexError, ValueError):
            continue
    return max_num + 1
