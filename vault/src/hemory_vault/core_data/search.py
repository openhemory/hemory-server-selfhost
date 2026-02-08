"""Full-text search operations.

Provides FTS5-based search across all utterances with context windows,
combined filters (keyword + time range + speaker), and pagination.
"""

from __future__ import annotations

import sqlite3
from typing import Any, Optional


def search_utterances(
    conn: sqlite3.Connection,
    keyword: str,
    start_date: Optional[str] = None,
    end_date: Optional[str] = None,
    speaker: Optional[str] = None,
    context_window: int = 0,
    limit: int = 20,
    offset: int = 0,
) -> dict[str, Any]:
    """Search utterances using FTS5 with optional filters.

    Args:
        conn: Database connection.
        keyword: FTS5 search query string.
        start_date: Filter conversations recorded_at >= start_date (ISO 8601).
        end_date: Filter conversations recorded_at <= end_date (ISO 8601).
        speaker: Filter by speaker name or voiceprint_id.
        context_window: Number of surrounding utterances to include (0 = none).
        limit: Max results per page (default 20).
        offset: Pagination offset.

    Returns:
        Dict with "items" (list of search result dicts), "total", "limit", "offset".
    """
    # Build the base query joining FTS results with utterances and conversations
    conditions: list[str] = ["utterances_fts MATCH ?"]
    params: list[Any] = [keyword]

    if start_date:
        conditions.append("c.recorded_at >= ?")
        params.append(start_date)
    if end_date:
        conditions.append("c.recorded_at <= ?")
        params.append(end_date)
    if speaker:
        conditions.append("""u.speaker_label IN (
            SELECT voiceprint_id FROM speakers WHERE name = ? OR voiceprint_id = ?
        )""")
        params.extend([speaker, speaker])

    where_clause = " AND ".join(conditions)

    # Count total matches
    count_sql = f"""
        SELECT COUNT(*) as total
        FROM utterances u
        JOIN utterances_fts f ON u.id = f.rowid
        JOIN conversations c ON u.conv_id = c.id
        WHERE {where_clause}
    """
    total = conn.execute(count_sql, params).fetchone()["total"]

    # Fetch matching utterances
    query_sql = f"""
        SELECT u.id, u.conv_id, u.seq, u.start_ms, u.end_ms,
               u.speaker_label, u.text,
               c.recorded_at, c.title as conv_title,
               highlight(utterances_fts, 0, '<mark>', '</mark>') as highlighted_text
        FROM utterances u
        JOIN utterances_fts f ON u.id = f.rowid
        JOIN conversations c ON u.conv_id = c.id
        WHERE {where_clause}
        ORDER BY c.recorded_at DESC, u.seq ASC
        LIMIT ? OFFSET ?
    """
    rows = conn.execute(query_sql, params + [limit, offset]).fetchall()

    items = []
    for row in rows:
        item = dict(row)

        # Resolve speaker name
        item["speaker_name"] = _resolve_speaker_name(conn, item.get("speaker_label"))

        # Add context window if requested
        if context_window > 0:
            item["context"] = _get_context_window(
                conn, item["conv_id"], item["seq"], context_window
            )

        items.append(item)

    return {
        "items": items,
        "total": total,
        "limit": limit,
        "offset": offset,
    }


def _resolve_speaker_name(conn: sqlite3.Connection, speaker_label: Optional[str]) -> Optional[str]:
    """Resolve a speaker_label to a human-readable name.

    Args:
        conn: Database connection.
        speaker_label: Speaker label (voiceprint_id) or None.

    Returns:
        Speaker name if found, otherwise the original label.
    """
    if not speaker_label:
        return None

    row = conn.execute(
        "SELECT name FROM speakers WHERE voiceprint_id = ?",
        (speaker_label,),
    ).fetchone()

    if row and row["name"]:
        return row["name"]
    return speaker_label


def _get_context_window(
    conn: sqlite3.Connection,
    conv_id: str,
    center_seq: int,
    window_size: int,
) -> list[dict[str, Any]]:
    """Get surrounding utterances as context.

    Args:
        conn: Database connection.
        conv_id: Conversation ID.
        center_seq: Sequence number of the matched utterance.
        window_size: Number of utterances before and after to include.

    Returns:
        List of utterance dicts (before + match + after), ordered by seq.
    """
    rows = conn.execute(
        """SELECT * FROM utterances
           WHERE conv_id = ?
             AND seq BETWEEN ? AND ?
           ORDER BY seq ASC""",
        (conv_id, center_seq - window_size, center_seq + window_size),
    ).fetchall()

    result = []
    for row in rows:
        item = dict(row)
        item["is_match"] = item["seq"] == center_seq
        item["speaker_name"] = _resolve_speaker_name(conn, item.get("speaker_label"))
        result.append(item)

    return result
