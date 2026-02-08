"""Speaker query operations.

Provides query functions for the global speaker index.
"""

from __future__ import annotations

import sqlite3
from typing import Any, Optional


def list_speakers(
    conn: sqlite3.Connection,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    """List all known speakers from the global index.

    Args:
        conn: Database connection.
        limit: Max results.
        offset: Pagination offset.

    Returns:
        Dict with "items" and "total".
    """
    total = conn.execute("SELECT COUNT(*) as total FROM speakers").fetchone()["total"]

    rows = conn.execute(
        """SELECT * FROM speakers
           ORDER BY last_seen DESC
           LIMIT ? OFFSET ?""",
        (limit, offset),
    ).fetchall()

    return {
        "items": [dict(row) for row in rows],
        "total": total,
        "limit": limit,
        "offset": offset,
    }


def get_speaker_detail(
    conn: sqlite3.Connection,
    voiceprint_id: str,
) -> Optional[dict[str, Any]]:
    """Get speaker details including associated conversations.

    Args:
        conn: Database connection.
        voiceprint_id: Voiceprint ID (e.g. "vp_001").

    Returns:
        Speaker dict with conversation list, or None if not found.
    """
    speaker = conn.execute(
        "SELECT * FROM speakers WHERE voiceprint_id = ?",
        (voiceprint_id,),
    ).fetchone()

    if not speaker:
        return None

    result = dict(speaker)

    # Find all conversations where this speaker appears
    conv_rows = conn.execute(
        """SELECT c.id, c.recorded_at, c.title, COUNT(u.id) as utterance_count
           FROM conversations c
           JOIN utterances u ON u.conv_id = c.id
           WHERE u.speaker_label = ?
           GROUP BY c.id
           ORDER BY c.recorded_at DESC""",
        (voiceprint_id,),
    ).fetchall()

    result["conversations"] = [dict(row) for row in conv_rows]
    return result


def find_speaker_by_name(
    conn: sqlite3.Connection,
    name: str,
) -> list[dict[str, Any]]:
    """Find speakers by name (partial match).

    Args:
        conn: Database connection.
        name: Speaker name to search for (case-insensitive partial match).

    Returns:
        List of matching speaker dicts.
    """
    rows = conn.execute(
        "SELECT * FROM speakers WHERE name LIKE ? ORDER BY last_seen DESC",
        (f"%{name}%",),
    ).fetchall()
    return [dict(row) for row in rows]
