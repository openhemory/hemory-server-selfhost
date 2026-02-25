"""MCP API Key management — device-specific keys stored as JSON files.

Keys are stored as SHA-256 hashes — the raw key is returned exactly once at
creation time and never persisted on the server.

Storage layout:
  - {user_id}/mcp.json          — per-user key details (key_hash, device_name, …)
  - mcp_keys_index.json         — global key_hash→user_id lookup (vault root)
"""

from __future__ import annotations

import hashlib
import json
import logging
import secrets
import threading
from datetime import datetime, timezone
from typing import Any, Optional

from hemory_vault.shared.storage.backend import StorageBackend

logger = logging.getLogger("hemory_vault.mcp.keys")

KEY_PREFIX = "hmk_"
KEY_BYTES = 32  # 256-bit random key
INDEX_PATH = "mcp_keys_index.json"

_keys_lock = threading.Lock()


def _user_mcp_path(user_id: str) -> str:
    return f"{user_id}/mcp.json"


def _now_iso() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _generate_key() -> str:
    return KEY_PREFIX + secrets.token_hex(KEY_BYTES)


def _hash_key(key: str) -> str:
    """SHA-256 hex digest — used as the storage identifier for a key."""
    return hashlib.sha256(key.encode()).hexdigest()


def _mask_key(key: str) -> str:
    """Displayable masked form: first 8 chars + '...' + last 4 chars."""
    return key[:8] + "..." + key[-4:] if len(key) > 12 else key


def _read_index(backend: StorageBackend) -> dict[str, str]:
    """Read global key→user_id index. Returns empty dict if not found.

    Lazily migrates old plaintext-key entries (``hmk_...``) to SHA-256 hashes.
    """
    try:
        text = backend.read_text(INDEX_PATH)
        index: dict[str, str] = json.loads(text)
    except FileNotFoundError:
        return {}

    migrated = False
    new_index: dict[str, str] = {}
    for k, v in index.items():
        if k.startswith(KEY_PREFIX):
            # Old format: raw key → user_id  →  hash(key) → user_id
            new_index[_hash_key(k)] = v
            migrated = True
        else:
            new_index[k] = v

    if migrated:
        _write_index(backend, new_index)
        logger.info("Migrated %d old plaintext index entries to hashed format", 
                     len(index) - len(index) + sum(1 for k in index if k.startswith(KEY_PREFIX)))
    return new_index


def _write_index(backend: StorageBackend, index: dict[str, str]) -> None:
    backend.write_text(INDEX_PATH, json.dumps(index, indent=2))


def _read_user_keys(backend: StorageBackend, user_id: str) -> list[dict[str, Any]]:
    """Read per-user mcp.json. Returns empty list if not found.

    Lazily migrates old records that have a plaintext ``id`` field to the new
    ``key_hash`` + ``id_masked`` format.  The raw key is hashed and removed so
    it is no longer stored on disk.  The global index is also updated.
    """
    try:
        text = backend.read_text(_user_mcp_path(user_id))
        data = json.loads(text)
        keys: list[dict[str, Any]] = data.get("keys", [])
    except FileNotFoundError:
        return []

    migrated_pairs: list[tuple[str, str]] = []  # (old_raw_key, new_hash)
    for k in keys:
        if "id" in k and "key_hash" not in k:
            raw = k.pop("id")
            h = _hash_key(raw)
            k["key_hash"] = h
            k.setdefault("id_masked", _mask_key(raw))
            migrated_pairs.append((raw, h))

    if migrated_pairs:
        _write_user_keys(backend, user_id, keys)
        # Also migrate the global index for these keys
        try:
            idx_text = backend.read_text(INDEX_PATH)
            index: dict[str, str] = json.loads(idx_text)
        except FileNotFoundError:
            index = {}
        for raw, h in migrated_pairs:
            if raw in index:
                index[h] = index.pop(raw)
        _write_index(backend, index)
        logger.info("Migrated %d old plaintext key records for user=%s...",
                     len(migrated_pairs), user_id[:10])

    return keys


def _write_user_keys(backend: StorageBackend, user_id: str, keys: list[dict[str, Any]]) -> None:
    backend.write_text(
        _user_mcp_path(user_id),
        json.dumps({"keys": keys}, indent=2, ensure_ascii=False),
    )


def create_api_key(
    backend: StorageBackend,
    user_id: str,
    device_name: str,
) -> dict[str, Any]:
    """Create a new MCP API key for a device.

    Returns the raw key (shown once) plus metadata. The raw key is never stored.
    """
    key = _generate_key()
    key_hash = _hash_key(key)
    id_masked = _mask_key(key)
    now = _now_iso()

    record = {
        "key_hash": key_hash,
        "id_masked": id_masked,
        "device_name": device_name,
        "created_at": now,
        "last_used_at": None,
        "revoked": False,
    }

    with _keys_lock:
        keys = _read_user_keys(backend, user_id)
        keys.append(record)
        _write_user_keys(backend, user_id, keys)

        index = _read_index(backend)
        index[key_hash] = user_id
        _write_index(backend, index)

    logger.info("Created MCP API key for user=%s... device=%s", user_id[:10], device_name)
    return {
        "raw_key": key,
        "id_masked": id_masked,
        "device_name": device_name,
        "created_at": now,
        "revoked": False,
    }


def list_api_keys(backend: StorageBackend, user_id: str) -> list[dict[str, Any]]:
    """List all MCP API keys for a user (only masked ids, no secrets)."""
    keys = _read_user_keys(backend, user_id)
    result = []
    for k in keys:
        result.append({
            "id_masked": k["id_masked"],
            "device_name": k["device_name"],
            "created_at": k["created_at"],
            "last_used_at": k.get("last_used_at"),
            "revoked": k["revoked"],
        })
    return result


def revoke_api_key(backend: StorageBackend, user_id: str, id_masked: str) -> bool:
    """Revoke an API key by its masked id.

    Returns True if a key was found and revoked.
    """
    with _keys_lock:
        keys = _read_user_keys(backend, user_id)
        found = False
        revoked_hash = None

        for k in keys:
            if k["id_masked"] == id_masked and not k["revoked"]:
                k["revoked"] = True
                revoked_hash = k["key_hash"]
                found = True
                break

        if found:
            _write_user_keys(backend, user_id, keys)
            index = _read_index(backend)
            if revoked_hash and revoked_hash in index:
                del index[revoked_hash]
                _write_index(backend, index)
            logger.info("Revoked MCP API key for user=%s... id=%s", user_id[:10], id_masked)

    return found


def verify_api_key(backend: StorageBackend, key: str) -> Optional[str]:
    """Verify an API key and return the user_id if valid.

    Hashes the incoming key and looks up the hash in the global index.
    Also updates last_used_at on the key record.
    Returns None if key is invalid or revoked.
    """
    if not key.startswith(KEY_PREFIX):
        return None

    key_hash = _hash_key(key)

    with _keys_lock:
        index = _read_index(backend)
        user_id = index.get(key_hash)
        if not user_id:
            return None

        keys = _read_user_keys(backend, user_id)
        for k in keys:
            if k["key_hash"] == key_hash:
                if k["revoked"]:
                    return None
                k["last_used_at"] = _now_iso()
                _write_user_keys(backend, user_id, keys)
                return user_id

    return None


def delete_api_key(backend: StorageBackend, user_id: str, id_masked: str) -> bool:
    """Permanently delete an API key by its masked id.

    Returns True if a key was found and deleted.
    """
    with _keys_lock:
        keys = _read_user_keys(backend, user_id)
        deleted_hash = None

        for i, k in enumerate(keys):
            if k["id_masked"] == id_masked:
                deleted_hash = k["key_hash"]
                keys.pop(i)
                break

        if deleted_hash:
            _write_user_keys(backend, user_id, keys)
            index = _read_index(backend)
            if deleted_hash in index:
                del index[deleted_hash]
                _write_index(backend, index)
            logger.info("Deleted MCP API key for user=%s... id=%s", user_id[:10], id_masked)
            return True

    return False
