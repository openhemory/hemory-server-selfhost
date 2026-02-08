"""index.db management - SQLite index for query acceleration.

Each user has an independent index.db. The index can be fully rebuilt
from the filesystem (it is NOT the source of truth — SRT files are).

Tables:
    schema_version  — tracks DB schema version for migrations
    conversations   — conversation index
    utterances      — utterance index (one row per SRT entry)
    utterances_fts  — FTS5 virtual table for full-text search
    speakers        — global speaker index
"""

from __future__ import annotations

import json
import re
import sqlite3
from pathlib import Path
from typing import Any, Optional


# Current schema version — bump when schema changes
SCHEMA_VERSION = 1

# Validate user_id to prevent path traversal
_USER_ID_PATTERN = re.compile(r'^[a-zA-Z0-9_-]+$')


def _validate_user_id(user_id: str) -> None:
    """Validate user_id to prevent path traversal attacks.
    
    Args:
        user_id: User identifier to validate.
        
    Raises:
        ValueError: If user_id contains invalid characters.
    """
    if not _USER_ID_PATTERN.match(user_id):
        raise ValueError(f"Invalid user_id format: {user_id}")
    if user_id in ('.', '..') or '/' in user_id or '\\' in user_id:
        raise ValueError(f"Path traversal detected in user_id: {user_id}")


# --- Database Creation & Connection ---


def get_db_path(vault_data_path: Path, user_id: str) -> Path:
    """Get the path to a user's index.db.

    Args:
        vault_data_path: Vault root directory.
        user_id: User identifier.

    Returns:
        Absolute path to index.db.
        
    Raises:
        ValueError: If user_id is invalid or contains path traversal.
    """
    _validate_user_id(user_id)
    return vault_data_path / user_id / "index.db"


def connect(db_path: Path) -> sqlite3.Connection:
    """Open a connection to index.db with WAL mode enabled.

    Args:
        db_path: Path to the SQLite database file.

    Returns:
        sqlite3.Connection with WAL mode and foreign keys enabled.
    """
    conn = sqlite3.connect(str(db_path))
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA journal_mode=WAL")
    conn.execute("PRAGMA foreign_keys=ON")
    return conn


def init_db(db_path: Path) -> sqlite3.Connection:
    """Create and initialize index.db with all tables.

    Args:
        db_path: Path to create the database at.

    Returns:
        sqlite3.Connection to the initialized database.
    """
    db_path.parent.mkdir(parents=True, exist_ok=True)
    conn = connect(db_path)

    conn.executescript(_CREATE_SCHEMA_SQL)
    conn.execute(
        "INSERT OR REPLACE INTO schema_version (id, version) VALUES (1, ?)",
        (SCHEMA_VERSION,),
    )
    conn.commit()
    return conn


_CREATE_SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS schema_version (
    id      INTEGER PRIMARY KEY CHECK (id = 1),
    version INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS conversations (
    id            TEXT PRIMARY KEY,   -- conv_YYYYMMDD_HHmmss[_NN]
    path          TEXT NOT NULL,      -- relative path from user root
    recorded_at   TEXT NOT NULL,      -- ISO 8601 timestamp
    duration_ms   INTEGER,           -- audio duration in milliseconds
    status        TEXT NOT NULL DEFAULT 'ingested',  -- ingested/processing/complete/error
    title         TEXT,              -- optional title (from summary)
    utterance_count INTEGER DEFAULT 0,
    created_at    TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE INDEX IF NOT EXISTS idx_conversations_recorded_at
    ON conversations(recorded_at DESC);

CREATE TABLE IF NOT EXISTS utterances (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    conv_id       TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
    seq           INTEGER NOT NULL,  -- SRT sequence number (1-based)
    start_ms      INTEGER NOT NULL,  -- start time in milliseconds
    end_ms        INTEGER NOT NULL,  -- end time in milliseconds
    speaker_label TEXT,              -- spk_NN label from SRT
    text          TEXT NOT NULL,     -- utterance text content
    UNIQUE(conv_id, seq)
);

CREATE INDEX IF NOT EXISTS idx_utterances_conv_id ON utterances(conv_id);
CREATE INDEX IF NOT EXISTS idx_utterances_speaker ON utterances(speaker_label);

CREATE VIRTUAL TABLE IF NOT EXISTS utterances_fts USING fts5(
    text,
    content='utterances',
    content_rowid='id',
    tokenize='unicode61'
);

-- Triggers to keep FTS in sync with utterances table
CREATE TRIGGER IF NOT EXISTS utterances_ai AFTER INSERT ON utterances BEGIN
    INSERT INTO utterances_fts(rowid, text) VALUES (new.id, new.text);
END;

CREATE TRIGGER IF NOT EXISTS utterances_ad AFTER DELETE ON utterances BEGIN
    INSERT INTO utterances_fts(utterances_fts, rowid, text)
        VALUES('delete', old.id, old.text);
END;

CREATE TRIGGER IF NOT EXISTS utterances_au AFTER UPDATE ON utterances BEGIN
    INSERT INTO utterances_fts(utterances_fts, rowid, text)
        VALUES('delete', old.id, old.text);
    INSERT INTO utterances_fts(rowid, text) VALUES (new.id, new.text);
END;

CREATE TABLE IF NOT EXISTS speakers (
    voiceprint_id TEXT PRIMARY KEY,  -- vp_NNN
    name          TEXT,              -- human-readable name (nullable)
    first_seen    TEXT NOT NULL,     -- ISO 8601 timestamp
    last_seen     TEXT NOT NULL,     -- ISO 8601 timestamp
    session_count INTEGER DEFAULT 1  -- number of sessions this speaker appears in
);
"""


# --- Schema Version Management ---


def check_schema_version(conn: sqlite3.Connection) -> int:
    """Check the current schema version.

    Args:
        conn: Database connection.

    Returns:
        Current schema version number, or 0 if table doesn't exist.
    """
    try:
        row = conn.execute("SELECT version FROM schema_version WHERE id = 1").fetchone()
        return row["version"] if row else 0
    except sqlite3.OperationalError:
        return 0


def needs_rebuild(conn: sqlite3.Connection) -> bool:
    """Check if the database needs a rebuild due to schema changes.

    Args:
        conn: Database connection.

    Returns:
        True if schema version doesn't match current version.
    """
    return check_schema_version(conn) != SCHEMA_VERSION


# --- Index Updates ---


def index_conversation(
    conn: sqlite3.Connection,
    conv_id: str,
    path: str,
    recorded_at: str,
    duration_ms: Optional[int] = None,
    status: str = "ingested",
) -> None:
    """Insert or update a conversation in the index.

    Args:
        conn: Database connection.
        conv_id: Conversation ID.
        path: Relative path from user root.
        recorded_at: ISO 8601 timestamp.
        duration_ms: Audio duration in milliseconds.
        status: Processing status.
    """
    conn.execute(
        """INSERT OR REPLACE INTO conversations
           (id, path, recorded_at, duration_ms, status)
           VALUES (?, ?, ?, ?, ?)""",
        (conv_id, path, recorded_at, duration_ms, status),
    )


def index_utterances(
    conn: sqlite3.Connection,
    conv_id: str,
    utterances: list[dict[str, Any]],
) -> None:
    """Insert utterances for a conversation into the index.

    Also updates the conversation's utterance_count.

    Args:
        conn: Database connection.
        conv_id: Conversation ID.
        utterances: List of dicts with keys: seq, start_ms, end_ms, speaker_label, text.
    """
    # Clear existing utterances for this conversation (for re-indexing)
    conn.execute("DELETE FROM utterances WHERE conv_id = ?", (conv_id,))

    conn.executemany(
        """INSERT INTO utterances (conv_id, seq, start_ms, end_ms, speaker_label, text)
           VALUES (?, ?, ?, ?, ?, ?)""",
        [
            (conv_id, u["seq"], u["start_ms"], u["end_ms"], u.get("speaker_label"), u["text"])
            for u in utterances
        ],
    )

    # Update utterance count
    conn.execute(
        "UPDATE conversations SET utterance_count = ? WHERE id = ?",
        (len(utterances), conv_id),
    )


def update_conversation_status(conn: sqlite3.Connection, conv_id: str, status: str) -> None:
    """Update the processing status of a conversation.

    Args:
        conn: Database connection.
        conv_id: Conversation ID.
        status: New status value.
    """
    conn.execute("UPDATE conversations SET status = ? WHERE id = ?", (status, conv_id))


def index_speaker(
    conn: sqlite3.Connection,
    voiceprint_id: str,
    name: Optional[str],
    timestamp: str,
) -> None:
    """Insert or update a speaker in the global speakers index.

    Args:
        conn: Database connection.
        voiceprint_id: Voiceprint ID (e.g. "vp_001").
        name: Speaker name (nullable).
        timestamp: ISO 8601 timestamp of the session.
    """
    existing = conn.execute(
        "SELECT * FROM speakers WHERE voiceprint_id = ?", (voiceprint_id,)
    ).fetchone()

    if existing:
        conn.execute(
            """UPDATE speakers
               SET name = COALESCE(?, name),
                   last_seen = ?,
                   session_count = session_count + 1
               WHERE voiceprint_id = ?""",
            (name, timestamp, voiceprint_id),
        )
    else:
        conn.execute(
            """INSERT INTO speakers (voiceprint_id, name, first_seen, last_seen, session_count)
               VALUES (?, ?, ?, ?, 1)""",
            (voiceprint_id, name, timestamp, timestamp),
        )


def update_speaker_name(conn: sqlite3.Connection, voiceprint_id: str, name: str) -> None:
    """Update a speaker's name in the index.

    Args:
        conn: Database connection.
        voiceprint_id: Voiceprint ID.
        name: New speaker name.
    """
    conn.execute(
        "UPDATE speakers SET name = ? WHERE voiceprint_id = ?",
        (name, voiceprint_id),
    )


# --- Rebuild Index ---


def rebuild_index(
    vault_data_path: Path,
    user_id: Optional[str] = None,
    all_users: bool = False,
    incremental: bool = False,
) -> None:
    """Rebuild index.db from filesystem.

    Args:
        vault_data_path: Vault root directory.
        user_id: Specific user to rebuild (mutually exclusive with all_users).
        all_users: Rebuild for all users.
        incremental: Only index conversations not already in the index.
    """
    if all_users:
        # List all user directories
        user_dirs = [
            d.name
            for d in vault_data_path.iterdir()
            if d.is_dir() and not d.name.startswith(".")
        ]
        for uid in sorted(user_dirs):
            print(f"Rebuilding index for user: {uid}")
            _rebuild_user_index(vault_data_path, uid, incremental)
    elif user_id:
        print(f"Rebuilding index for user: {user_id}")
        _rebuild_user_index(vault_data_path, user_id, incremental)


def _rebuild_user_index(vault_data_path: Path, user_id: str, incremental: bool) -> None:
    """Rebuild index.db for a single user.

    Args:
        vault_data_path: Vault root directory.
        user_id: User identifier.
        incremental: Only index new conversations.
    """
    from hemory_vault.core_data.srt_parser import parse_srt

    db_path = get_db_path(vault_data_path, user_id)
    user_dir = vault_data_path / user_id
    conv_base = user_dir / "conversations"

    if not conv_base.is_dir():
        print(f"  No conversations directory found for {user_id}")
        return

    if not incremental and db_path.exists():
        db_path.unlink()

    conn = init_db(db_path)

    # Get existing conv_ids if incremental
    existing_ids: set[str] = set()
    if incremental:
        rows = conn.execute("SELECT id FROM conversations").fetchall()
        existing_ids = {row["id"] for row in rows}

    # Scan filesystem
    conv_dirs = []
    for month_dir in sorted(conv_base.iterdir()):
        if not month_dir.is_dir():
            continue
        for conv_dir in sorted(month_dir.iterdir()):
            if not conv_dir.is_dir() or not conv_dir.name.startswith("conv_"):
                continue
            conv_dirs.append(conv_dir)

    total = len(conv_dirs)
    indexed = 0

    for i, conv_dir in enumerate(conv_dirs, 1):
        conv_id = conv_dir.name

        if incremental and conv_id in existing_ids:
            continue

        srt_path = conv_dir / "conv.srt"
        meta_path = conv_dir / "meta.json"

        if not srt_path.exists():
            print(f"  [{i}/{total}] Skipping {conv_id} (no conv.srt)")
            continue

        # Read meta
        recorded_at = ""
        duration_ms = None
        if meta_path.exists():
            meta = json.loads(meta_path.read_text())
            recorded_at = meta.get("created_at", "")
            audio_info = meta.get("audio", {})
            duration_ms = audio_info.get("duration_ms")

        # Parse SRT
        srt_content = srt_path.read_text()
        utterances = parse_srt(srt_content)

        # Relative path from user root
        rel_path = str(conv_dir.relative_to(user_dir))

        # Index
        index_conversation(conn, conv_id, rel_path, recorded_at, duration_ms, "complete")
        index_utterances(conn, conv_id, utterances)

        indexed += 1
        print(f"  [{i}/{total}] Indexed {conv_id} ({len(utterances)} utterances)")

    conn.commit()
    conn.close()
    print(f"  Done: {indexed} conversations indexed ({total} total)")
