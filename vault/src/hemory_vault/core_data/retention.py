"""Data retention policy enforcement.

Supports configurable retention_days. Cleans up old conversations
while preserving voiceprints, global hemory.md, and speaker index.
"""

from __future__ import annotations

from datetime import datetime, timedelta, timezone
from pathlib import Path

from hemory_vault.shared.storage.backend import StorageBackend
from hemory_vault.shared.storage.index import connect, get_db_path


def enforce_retention(
    backend: StorageBackend,
    vault_data_path: Path,
    user_id: str,
    retention_days: int,
) -> dict[str, int]:
    """Enforce data retention policy for a user.

    Deletes conversations older than retention_days. Preserves:
    - Global hemory.md
    - voiceprints/ directory
    - speakers table in index.db (global speaker records remain)

    Args:
        backend: Storage backend.
        vault_data_path: Vault root directory.
        user_id: User identifier.
        retention_days: Delete conversations older than this many days.

    Returns:
        Dict with "deleted_count" and "freed_conversations" (list of conv_ids).
    """
    cutoff = datetime.now(timezone.utc) - timedelta(days=retention_days)
    cutoff_str = cutoff.isoformat()

    db_path = get_db_path(vault_data_path, user_id)
    if not db_path.exists():
        return {"deleted_count": 0, "freed_conversations": []}

    conn = connect(db_path)

    # Find conversations older than cutoff
    rows = conn.execute(
        "SELECT id, path FROM conversations WHERE recorded_at < ?",
        (cutoff_str,),
    ).fetchall()

    deleted_ids: list[str] = []

    for row in rows:
        conv_id = row["id"]
        conv_path = f"{user_id}/{row['path']}"

        # Delete conversation directory from storage
        try:
            if backend.exists(conv_path):
                backend.delete_tree(conv_path)
        except Exception as e:
            print(f"Warning: failed to delete {conv_path}: {e}")
            continue

        # Delete from index (CASCADE will remove utterances + FTS)
        conn.execute("DELETE FROM conversations WHERE id = ?", (conv_id,))
        deleted_ids.append(conv_id)

    conn.commit()

    # Clean up empty month directories
    _cleanup_empty_month_dirs(backend, user_id)

    conn.close()

    return {
        "deleted_count": len(deleted_ids),
        "freed_conversations": deleted_ids,
    }


def _cleanup_empty_month_dirs(backend: StorageBackend, user_id: str) -> None:
    """Remove empty month directories under conversations/.

    Args:
        backend: Storage backend.
        user_id: User identifier.
    """
    conv_base = f"{user_id}/conversations"
    if not backend.exists(conv_base):
        return

    for month_dir in backend.list(conv_base):
        month_path = f"{conv_base}/{month_dir}"
        children = backend.list(month_path)
        if not children:
            backend.delete_tree(month_path)


def get_retention_candidates(
    vault_data_path: Path,
    user_id: str,
    retention_days: int,
) -> list[dict[str, str]]:
    """Preview which conversations would be deleted by retention policy.

    Args:
        vault_data_path: Vault root directory.
        user_id: User identifier.
        retention_days: Retention threshold in days.

    Returns:
        List of dicts with "id" and "recorded_at" for conversations that
        would be deleted.
    """
    cutoff = datetime.now(timezone.utc) - timedelta(days=retention_days)
    cutoff_str = cutoff.isoformat()

    db_path = get_db_path(vault_data_path, user_id)
    if not db_path.exists():
        return []

    conn = connect(db_path)
    rows = conn.execute(
        "SELECT id, recorded_at FROM conversations WHERE recorded_at < ? ORDER BY recorded_at ASC",
        (cutoff_str,),
    ).fetchall()
    conn.close()

    return [{"id": row["id"], "recorded_at": row["recorded_at"]} for row in rows]
