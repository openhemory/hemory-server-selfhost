"""Tests for core data layer — queries, search, context, retention."""

from __future__ import annotations

import sqlite3
import pytest
from pathlib import Path

from hemory_vault.shared.storage.local import LocalStorageBackend
from hemory_vault.core_data.filesystem import (
    create_conversation_dir,
    init_user_space,
    write_meta,
    write_speakers,
    write_srt,
    write_summary,
    write_session_context,
)
from hemory_vault.shared.storage.index import (
    index_conversation,
    index_speaker,
    index_utterances,
    init_db,
)
from hemory_vault.core_data.queries import (
    get_conversation,
    get_utterance_by_uri,
    get_utterances_by_conversation,
    get_utterances_by_time_range,
    list_conversations,
)
from hemory_vault.core_data.speakers import get_speaker_detail, list_speakers
from hemory_vault.core_data.search import search_utterances
from hemory_vault.core_data.context import merge_context, read_global_context, read_session_context
from hemory_vault.core_data.retention import enforce_retention, get_retention_candidates


USER_ID = "user_test"
CONV_ID_1 = "conv_20251201_100000"
CONV_ID_2 = "conv_20251215_140000"


@pytest.fixture
def backend(tmp_path: Path) -> LocalStorageBackend:
    return LocalStorageBackend(tmp_path)


@pytest.fixture
def db_conn(tmp_path: Path) -> sqlite3.Connection:
    db_path = tmp_path / USER_ID / "index.db"
    return init_db(db_path)


@pytest.fixture
def populated(backend: LocalStorageBackend, db_conn: sqlite3.Connection):
    """Set up a user space with two conversations."""
    init_user_space(backend, USER_ID)

    # Conv 1
    create_conversation_dir(backend, USER_ID, CONV_ID_1)
    srt1 = "1\n00:00:01,000 --> 00:00:02,000\n[spk_00] Hello\n\n2\n00:00:03,000 --> 00:00:04,000\n[spk_01] World\n"
    write_srt(backend, USER_ID, CONV_ID_1, srt1)
    write_meta(backend, USER_ID, CONV_ID_1, {"conv_id": CONV_ID_1, "created_at": "2025-12-01T10:00:00Z"})
    write_speakers(backend, USER_ID, CONV_ID_1, {"spk_00": {"name": "Alice", "voiceprint_id": "vp_001"}, "spk_01": {"name": None, "voiceprint_id": "vp_002"}})
    write_summary(backend, USER_ID, CONV_ID_1, "# Summary 1")

    index_conversation(db_conn, CONV_ID_1, f"conversations/202512/{CONV_ID_1}", "2025-12-01T10:00:00Z", 4000, "complete")
    index_utterances(db_conn, CONV_ID_1, [
        {"seq": 1, "start_ms": 1000, "end_ms": 2000, "speaker_label": "vp_001", "text": "Hello"},
        {"seq": 2, "start_ms": 3000, "end_ms": 4000, "speaker_label": "vp_002", "text": "World"},
    ])
    index_speaker(db_conn, "vp_001", "Alice", "2025-12-01T10:00:00Z")
    index_speaker(db_conn, "vp_002", None, "2025-12-01T10:00:00Z")

    # Conv 2
    create_conversation_dir(backend, USER_ID, CONV_ID_2)
    srt2 = "1\n00:00:01,000 --> 00:00:03,000\n[spk_00] Meeting about project\n"
    write_srt(backend, USER_ID, CONV_ID_2, srt2)
    write_meta(backend, USER_ID, CONV_ID_2, {"conv_id": CONV_ID_2, "created_at": "2025-12-15T14:00:00Z"})

    index_conversation(db_conn, CONV_ID_2, f"conversations/202512/{CONV_ID_2}", "2025-12-15T14:00:00Z", 3000, "complete")
    index_utterances(db_conn, CONV_ID_2, [
        {"seq": 1, "start_ms": 1000, "end_ms": 3000, "speaker_label": "vp_001", "text": "Meeting about project"},
    ])

    db_conn.commit()
    return backend, db_conn


class TestListConversations:
    def test_list_all(self, populated) -> None:
        backend, conn = populated
        result = list_conversations(conn)
        assert result["total"] == 2
        assert len(result["items"]) == 2
        # Ordered by recorded_at DESC
        assert result["items"][0]["id"] == CONV_ID_2

    def test_pagination(self, populated) -> None:
        _, conn = populated
        result = list_conversations(conn, limit=1, offset=0)
        assert result["total"] == 2
        assert len(result["items"]) == 1

    def test_date_filter(self, populated) -> None:
        _, conn = populated
        result = list_conversations(conn, start_date="2025-12-10T00:00:00Z")
        assert result["total"] == 1
        assert result["items"][0]["id"] == CONV_ID_2


class TestGetConversation:
    def test_found(self, populated) -> None:
        backend, conn = populated
        result = get_conversation(conn, backend, USER_ID, CONV_ID_1)
        assert result is not None
        assert result["id"] == CONV_ID_1
        assert result["meta"] is not None
        assert result["speakers"] is not None
        assert result["summary"] == "# Summary 1"

    def test_not_found(self, populated) -> None:
        backend, conn = populated
        result = get_conversation(conn, backend, USER_ID, "conv_99990101_000000")
        assert result is None


class TestUtteranceQueries:
    def test_by_conversation(self, populated) -> None:
        _, conn = populated
        utts = get_utterances_by_conversation(conn, CONV_ID_1)
        assert len(utts) == 2
        assert utts[0]["seq"] == 1

    def test_by_uri(self, populated) -> None:
        _, conn = populated
        utt = get_utterance_by_uri(conn, CONV_ID_1, 2)
        assert utt is not None
        assert utt["text"] == "World"

    def test_by_uri_not_found(self, populated) -> None:
        _, conn = populated
        assert get_utterance_by_uri(conn, CONV_ID_1, 99) is None

    def test_by_time_range(self, populated) -> None:
        _, conn = populated
        utts = get_utterances_by_time_range(conn, CONV_ID_1, 0, 2500)
        assert len(utts) == 1
        assert utts[0]["text"] == "Hello"


class TestSpeakerQueries:
    def test_list(self, populated) -> None:
        _, conn = populated
        result = list_speakers(conn)
        assert result["total"] == 2

    def test_detail(self, populated) -> None:
        _, conn = populated
        detail = get_speaker_detail(conn, "vp_001")
        assert detail is not None
        assert detail["name"] == "Alice"
        assert len(detail["conversations"]) == 2  # appears in both convs


class TestSearch:
    def test_keyword_search(self, populated) -> None:
        _, conn = populated
        result = search_utterances(conn, "Hello")
        assert result["total"] == 1
        assert result["items"][0]["text"] == "Hello"

    def test_search_with_context(self, populated) -> None:
        _, conn = populated
        result = search_utterances(conn, "Hello", context_window=1)
        assert result["total"] == 1
        item = result["items"][0]
        assert "context" in item
        assert len(item["context"]) >= 1

    def test_search_no_results(self, populated) -> None:
        _, conn = populated
        result = search_utterances(conn, "nonexistent_word_xyz")
        assert result["total"] == 0


class TestContext:
    def test_global_context(self, populated) -> None:
        backend, _ = populated
        ctx = read_global_context(backend, USER_ID)
        assert "Hemory Context" in ctx

    def test_session_context_empty(self, populated) -> None:
        backend, _ = populated
        ctx = read_session_context(backend, USER_ID, CONV_ID_1)
        assert ctx == ""

    def test_merge_global_only(self, populated) -> None:
        backend, _ = populated
        merged = merge_context(backend, USER_ID)
        assert "Hemory Context" in merged

    def test_merge_with_session(self, populated) -> None:
        backend, _ = populated
        write_session_context(backend, USER_ID, CONV_ID_1, "Session specific info")
        merged = merge_context(backend, USER_ID, CONV_ID_1)
        assert "Hemory Context" in merged
        assert "Session specific info" in merged
        assert "Session Context" in merged


class TestRetention:
    def test_get_candidates(self, populated, tmp_path: Path) -> None:
        _, conn = populated
        # Both conversations are from Dec 2025 — with 0 days retention, both are candidates
        candidates = get_retention_candidates(tmp_path, USER_ID, retention_days=0)
        assert len(candidates) == 2

    def test_enforce_retention(self, populated, tmp_path: Path) -> None:
        backend, conn = populated
        conn.close()  # enforce_retention opens its own connection
        result = enforce_retention(backend, tmp_path, USER_ID, retention_days=0)
        assert result["deleted_count"] == 2
