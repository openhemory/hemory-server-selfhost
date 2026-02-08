"""Tests for index.db management."""

from __future__ import annotations

import sqlite3
import pytest
from pathlib import Path

from hemory_vault.shared.storage.index import (
    SCHEMA_VERSION,
    check_schema_version,
    index_conversation,
    index_speaker,
    index_utterances,
    init_db,
    needs_rebuild,
    update_conversation_status,
    update_speaker_name,
)


@pytest.fixture
def db_path(tmp_path: Path) -> Path:
    return tmp_path / "test_user" / "index.db"


@pytest.fixture
def conn(db_path: Path) -> sqlite3.Connection:
    c = init_db(db_path)
    yield c
    c.close()


class TestInitDb:
    def test_creates_file(self, db_path: Path) -> None:
        init_db(db_path)
        assert db_path.exists()

    def test_creates_tables(self, conn: sqlite3.Connection) -> None:
        tables = conn.execute(
            "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name"
        ).fetchall()
        table_names = [t["name"] for t in tables]
        assert "conversations" in table_names
        assert "utterances" in table_names
        assert "speakers" in table_names
        assert "schema_version" in table_names

    def test_creates_fts(self, conn: sqlite3.Connection) -> None:
        tables = conn.execute(
            "SELECT name FROM sqlite_master WHERE type='table' AND name='utterances_fts'"
        ).fetchall()
        assert len(tables) == 1

    def test_wal_mode(self, conn: sqlite3.Connection) -> None:
        mode = conn.execute("PRAGMA journal_mode").fetchone()
        assert mode[0] == "wal"

    def test_schema_version(self, conn: sqlite3.Connection) -> None:
        assert check_schema_version(conn) == SCHEMA_VERSION

    def test_needs_rebuild_false(self, conn: sqlite3.Connection) -> None:
        assert needs_rebuild(conn) is False


class TestIndexConversation:
    def test_insert(self, conn: sqlite3.Connection) -> None:
        index_conversation(conn, "conv_20251203_140000", "conversations/202512/conv_20251203_140000", "2025-12-03T14:00:00Z", 60000)
        conn.commit()
        row = conn.execute("SELECT * FROM conversations WHERE id = ?", ("conv_20251203_140000",)).fetchone()
        assert row is not None
        assert row["duration_ms"] == 60000
        assert row["status"] == "ingested"

    def test_replace(self, conn: sqlite3.Connection) -> None:
        index_conversation(conn, "conv_20251203_140000", "path1", "2025-12-03T14:00:00Z")
        index_conversation(conn, "conv_20251203_140000", "path2", "2025-12-03T14:00:00Z", status="complete")
        conn.commit()
        row = conn.execute("SELECT * FROM conversations WHERE id = ?", ("conv_20251203_140000",)).fetchone()
        assert row["path"] == "path2"
        assert row["status"] == "complete"


class TestIndexUtterances:
    def test_insert(self, conn: sqlite3.Connection) -> None:
        index_conversation(conn, "conv_20251203_140000", "path", "2025-12-03T14:00:00Z")
        utterances = [
            {"seq": 1, "start_ms": 1000, "end_ms": 2000, "speaker_label": "spk_00", "text": "Hello world"},
            {"seq": 2, "start_ms": 3000, "end_ms": 4000, "speaker_label": "spk_01", "text": "How are you"},
        ]
        index_utterances(conn, "conv_20251203_140000", utterances)
        conn.commit()

        rows = conn.execute("SELECT * FROM utterances WHERE conv_id = ? ORDER BY seq", ("conv_20251203_140000",)).fetchall()
        assert len(rows) == 2
        assert rows[0]["text"] == "Hello world"
        assert rows[1]["speaker_label"] == "spk_01"

        # Check utterance count updated
        conv = conn.execute("SELECT utterance_count FROM conversations WHERE id = ?", ("conv_20251203_140000",)).fetchone()
        assert conv["utterance_count"] == 2

    def test_reindex_clears_old(self, conn: sqlite3.Connection) -> None:
        index_conversation(conn, "conv_20251203_140000", "path", "2025-12-03T14:00:00Z")
        utterances1 = [{"seq": 1, "start_ms": 0, "end_ms": 1000, "text": "Old text"}]
        index_utterances(conn, "conv_20251203_140000", utterances1)
        utterances2 = [{"seq": 1, "start_ms": 0, "end_ms": 1000, "text": "New text"}]
        index_utterances(conn, "conv_20251203_140000", utterances2)
        conn.commit()

        rows = conn.execute("SELECT * FROM utterances WHERE conv_id = ?", ("conv_20251203_140000",)).fetchall()
        assert len(rows) == 1
        assert rows[0]["text"] == "New text"


class TestFTS:
    def test_fts_search(self, conn: sqlite3.Connection) -> None:
        index_conversation(conn, "conv_20251203_140000", "path", "2025-12-03T14:00:00Z")
        utterances = [
            {"seq": 1, "start_ms": 0, "end_ms": 1000, "speaker_label": "spk_00", "text": "The quick brown fox"},
            {"seq": 2, "start_ms": 1000, "end_ms": 2000, "speaker_label": "spk_01", "text": "Jumped over the lazy dog"},
        ]
        index_utterances(conn, "conv_20251203_140000", utterances)
        conn.commit()

        # FTS search
        rows = conn.execute(
            """SELECT u.* FROM utterances u
               JOIN utterances_fts f ON u.id = f.rowid
               WHERE utterances_fts MATCH 'fox'"""
        ).fetchall()
        assert len(rows) == 1
        assert rows[0]["text"] == "The quick brown fox"

    def test_fts_sync_on_delete(self, conn: sqlite3.Connection) -> None:
        index_conversation(conn, "conv_20251203_140000", "path", "2025-12-03T14:00:00Z")
        utterances = [{"seq": 1, "start_ms": 0, "end_ms": 1000, "text": "Unique searchable text"}]
        index_utterances(conn, "conv_20251203_140000", utterances)
        conn.commit()

        # Delete conversation (CASCADE)
        conn.execute("DELETE FROM conversations WHERE id = ?", ("conv_20251203_140000",))
        conn.commit()

        # FTS should be empty
        rows = conn.execute(
            "SELECT * FROM utterances_fts WHERE utterances_fts MATCH 'searchable'"
        ).fetchall()
        assert len(rows) == 0


class TestSpeakers:
    def test_index_speaker_new(self, conn: sqlite3.Connection) -> None:
        index_speaker(conn, "vp_001", "Alice", "2025-12-03T14:00:00Z")
        conn.commit()
        row = conn.execute("SELECT * FROM speakers WHERE voiceprint_id = ?", ("vp_001",)).fetchone()
        assert row["name"] == "Alice"
        assert row["session_count"] == 1

    def test_index_speaker_update(self, conn: sqlite3.Connection) -> None:
        index_speaker(conn, "vp_001", None, "2025-12-03T14:00:00Z")
        index_speaker(conn, "vp_001", "Alice", "2025-12-04T10:00:00Z")
        conn.commit()
        row = conn.execute("SELECT * FROM speakers WHERE voiceprint_id = ?", ("vp_001",)).fetchone()
        assert row["name"] == "Alice"
        assert row["session_count"] == 2
        assert row["last_seen"] == "2025-12-04T10:00:00Z"

    def test_update_speaker_name(self, conn: sqlite3.Connection) -> None:
        index_speaker(conn, "vp_001", None, "2025-12-03T14:00:00Z")
        update_speaker_name(conn, "vp_001", "Bob")
        conn.commit()
        row = conn.execute("SELECT * FROM speakers WHERE voiceprint_id = ?", ("vp_001",)).fetchone()
        assert row["name"] == "Bob"


class TestUpdateConversationStatus:
    def test_update(self, conn: sqlite3.Connection) -> None:
        index_conversation(conn, "conv_20251203_140000", "path", "2025-12-03T14:00:00Z")
        update_conversation_status(conn, "conv_20251203_140000", "complete")
        conn.commit()
        row = conn.execute("SELECT status FROM conversations WHERE id = ?", ("conv_20251203_140000",)).fetchone()
        assert row["status"] == "complete"
