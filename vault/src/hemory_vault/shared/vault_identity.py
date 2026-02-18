"""Vault identity — generate or load a persistent vault_id.

The vault_id is a UUID that uniquely identifies this Vault instance.
Resolution order:
  1. Config field (env var HEMORY_VAULT_VAULT_ID)
  2. Persisted file at {vault_data_path}/.vault_id
  3. Generate new UUID v4 and persist
"""

from __future__ import annotations

import logging
import uuid
from pathlib import Path

from hemory_vault.config import VaultConfig

logger = logging.getLogger(__name__)

_UUID_PATTERN_LEN = 36  # xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx


def _validate_uuid(value: str) -> str:
    """Validate that value is a legal UUID string. Raises ValueError if not."""
    try:
        parsed = uuid.UUID(value)
    except (ValueError, AttributeError) as exc:
        raise ValueError(f"Invalid vault_id format (expected UUID): {value!r}") from exc
    return str(parsed)


def get_or_create_vault_id(config: VaultConfig) -> str:
    """Return a stable vault_id for this instance.

    Resolution:
      1. ``config.vault_id`` (set via env var ``HEMORY_VAULT_VAULT_ID``)
      2. Read from ``{vault_data_path}/.vault_id``
      3. Generate UUID v4, write to file, return

    Raises:
        ValueError: If the vault_id from config or file is not a valid UUID.
    """
    # 1. Config / env var
    if config.vault_id:
        vid = _validate_uuid(config.vault_id.strip())
        logger.info("Vault ID from config: %s", vid)
        return vid

    # 2. Persisted file
    id_file = Path(config.vault_data_path) / ".vault_id"
    if id_file.exists():
        raw = id_file.read_text(encoding="utf-8").strip()
        if raw:
            vid = _validate_uuid(raw)
            logger.info("Vault ID from file: %s", vid)
            return vid

    # 3. Generate new
    vid = str(uuid.uuid4())
    id_file.parent.mkdir(parents=True, exist_ok=True)
    id_file.write_text(vid, encoding="utf-8")
    logger.info("Generated new Vault ID: %s (saved to %s)", vid, id_file)
    return vid
