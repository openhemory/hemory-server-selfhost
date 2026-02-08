"""Conversation and Utterance query operations.

Provides query functions for conversations and utterances using index.db.
"""

from __future__ import annotations

import json
import sqlite3
from typing import Any, Optional

from hemory_vault.shared.storage.backend import StorageBackend
from hemory_vault.core_data.filesystem import conv_dir_path


# --- Conversation Queries ---


def list_conversations(
    conn: sqlite3.Connection,
    limit: int = 20,
    offset: int = 0,
    start_date: Optional[str] = None,
    end_date: Optional[str] = None,
    speaker: Optional[str] = None,
    keyword: Optional[str] = None,
) -> dict[str, Any]:
    """List conversations with optional filtering and pagination.

    Args:
        conn: Database connection.
        limit: Max results per page (default 20).
        offset: Pagination offset.
        start_date: Filter by recorded_at >= start_date (ISO 8601).
        end_date: Filter by recorded_at <= end_date (ISO 8601).
        speaker: Filter by speaker name or voiceprint_id.
        keyword: Filter by FTS keyword match.

    Returns:
        Dict with "items" (list of conversation dicts) and "total" (count).
    """
    conditions: list[str] = []
    params: list[Any] = []

    if start_date:
        conditions.append("c.recorded_at >= ?")
        params.append(start_date)
    if end_date:
        conditions.append("c.recorded_at <= ?")
        params.append(end_date)

    # Speaker filter: find conv_ids where this speaker appears
    if speaker:
        conditions.append("""c.id IN (
            SELECT DISTINCT u.conv_id FROM utterances u
            JOIN speakers s ON u.speaker_label = s.voiceprint_id
            WHERE s.name = ? OR s.voiceprint_id = ?
        )""")
        params.extend([speaker, speaker])

    # Keyword filter: find conv_ids with matching utterances via FTS
    if keyword:
        conditions.append("""c.id IN (
            SELECT DISTINCT u.conv_id FROM utterances u
            JOIN utterances_fts f ON u.id = f.rowid
            WHERE utterances_fts MATCH ?
        )""")
        params.append(keyword)

    where_clause = " AND ".join(conditions) if conditions else "1=1"

    # Count total
    count_sql = f"SELECT COUNT(*) as total FROM conversations c WHERE {where_clause}"
    total = conn.execute(count_sql, params).fetchone()["total"]

    # Fetch page
    query_sql = f"""
        SELECT c.* FROM conversations c
        WHERE {where_clause}
        ORDER BY c.recorded_at DESC
        LIMIT ? OFFSET ?
    """
    rows = conn.execute(query_sql, params + [limit, offset]).fetchall()

    return {
        "items": [dict(row) for row in rows],
        "total": total,
        "limit": limit,
        "offset": offset,
    }


def get_conversation(
    conn: sqlite3.Connection,
    backend: StorageBackend,
    user_id: str,
    conv_id: str,
) -> Optional[dict[str, Any]]:
    """Get full conversation details including files.

    Args:
        conn: Database connection.
        backend: Storage backend.
        user_id: User identifier.
        conv_id: Conversation ID.

    Returns:
        Conversation dict with meta, speakers, summary, status. None if not found.
    """
    row = conn.execute(
        "SELECT * FROM conversations WHERE id = ?", (conv_id,)
    ).fetchone()

    if not row:
        return None

    result = dict(row)
    base_path = conv_dir_path(user_id, conv_id)

    # Load meta.json
    meta_path = f"{base_path}/meta.json"
    if backend.exists(meta_path):
        result["meta"] = json.loads(backend.read_text(meta_path))
    else:
        result["meta"] = None

    # Load speakers.json
    speakers_path = f"{base_path}/speakers.json"
    if backend.exists(speakers_path):
        result["speakers"] = json.loads(backend.read_text(speakers_path))
    else:
        result["speakers"] = None

    # Load summary.md
    summary_path = f"{base_path}/summary.md"
    if backend.exists(summary_path):
        result["summary"] = backend.read_text(summary_path)
    else:
        result["summary"] = None

    # Load session hemory.md
    hemory_path = f"{base_path}/hemory.md"
    if backend.exists(hemory_path):
        result["session_context"] = backend.read_text(hemory_path)
    else:
        result["session_context"] = None

    return result


# --- Utterance Queries ---


def get_utterances_by_conversation(
    conn: sqlite3.Connection,
    conv_id: str,
) -> list[dict[str, Any]]:
    """Get all utterances for a conversation, ordered by sequence.

    Args:
        conn: Database connection.
        conv_id: Conversation ID.

    Returns:
        List of utterance dicts.
    """
    rows = conn.execute(
        "SELECT * FROM utterances WHERE conv_id = ? ORDER BY seq ASC",
        (conv_id,),
    ).fetchall()
    return [dict(row) for row in rows]


def get_utterance_by_uri(
    conn: sqlite3.Connection,
    conv_id: str,
    seq: int,
) -> Optional[dict[str, Any]]:
    """Get a specific utterance by conv_id and sequence number (URI).

    Args:
        conn: Database connection.
        conv_id: Conversation ID.
        seq: SRT sequence number.

    Returns:
        Utterance dict or None.
    """
    row = conn.execute(
        "SELECT * FROM utterances WHERE conv_id = ? AND seq = ?",
        (conv_id, seq),
    ).fetchone()
    return dict(row) if row else None


def get_utterances_by_speaker(
    conn: sqlite3.Connection,
    speaker: str,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    """Get utterances by speaker (name or voiceprint_id) across all conversations.

    Args:
        conn: Database connection.
        speaker: Speaker name or voiceprint_id.
        limit: Max results.
        offset: Pagination offset.

    Returns:
        Dict with "items" and "total".
    """
    # Find speaker_labels associated with this speaker
    # speaker_label in utterances maps to voiceprint_id in speakers table
    # via the speakers.json mapping (stored in utterances.speaker_label)
    count_sql = """
        SELECT COUNT(*) as total FROM utterances u
        WHERE u.speaker_label IN (
            SELECT voiceprint_id FROM speakers WHERE name = ? OR voiceprint_id = ?
        )
    """
    total = conn.execute(count_sql, (speaker, speaker)).fetchone()["total"]

    query_sql = """
        SELECT u.*, c.recorded_at FROM utterances u
        JOIN conversations c ON u.conv_id = c.id
        WHERE u.speaker_label IN (
            SELECT voiceprint_id FROM speakers WHERE name = ? OR voiceprint_id = ?
        )
        ORDER BY c.recorded_at DESC, u.seq ASC
        LIMIT ? OFFSET ?
    """
    rows = conn.execute(query_sql, (speaker, speaker, limit, offset)).fetchall()

    return {
        "items": [dict(row) for row in rows],
        "total": total,
        "limit": limit,
        "offset": offset,
    }


def get_utterances_by_time_range(
    conn: sqlite3.Connection,
    conv_id: str,
    start_ms: int,
    end_ms: int,
) -> list[dict[str, Any]]:
    """Get utterances within a time range in a conversation.

    Args:
        conn: Database connection.
        conv_id: Conversation ID.
        start_ms: Start time in milliseconds.
        end_ms: End time in milliseconds.

    Returns:
        List of utterance dicts within the time range.
    """
    rows = conn.execute(
        """SELECT * FROM utterances
           WHERE conv_id = ? AND start_ms >= ? AND end_ms <= ?
           ORDER BY seq ASC""",
        (conv_id, start_ms, end_ms),
    ).fetchall()
    return [dict(row) for row in rows]
