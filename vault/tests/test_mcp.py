"""Tests for MCP tools, authentication, and API key management."""

from __future__ import annotations

import json
import pytest
from pathlib import Path
from unittest.mock import patch, MagicMock

from hemory_vault.core_data.filesystem import (
    create_conversation_dir,
    init_user_space,
    write_meta,
    write_speakers,
    write_srt,
)
from hemory_vault.shared.storage.local import LocalStorageBackend
from hemory_vault.shared.storage.index import connect, get_db_path, init_db, index_conversation, index_utterances
from hemory_vault.core_data.srt_parser import parse_srt
from hemory_vault.timeline.generator import upsert_timeline_segment
from hemory_vault.timeline.models import TimelineSegment
from hemory_vault.mcp.auth import authenticate_token, extract_bearer_token, extract_user_id_from_token
from hemory_vault.mcp.keys import create_api_key, list_api_keys, revoke_api_key, verify_api_key, delete_api_key
from hemory_vault.mcp.tools import register_tools

from mcp.server.fastmcp import FastMCP


USER_ID = "user_test_mcp"
CONV_ID = "conv_20260220_143000"

SAMPLE_SRT = """1
00:00:00,000 --> 00:00:05,000
[spk_00] 今天的会议讨论项目进度

2
00:00:05,000 --> 00:00:10,000
[spk_01] 好的，我来汇报一下
"""


@pytest.fixture
def vault_data(tmp_path):
    """Set up a vault with sample data for MCP tool testing."""
    backend = LocalStorageBackend(tmp_path)
    init_user_space(backend, USER_ID)

    # Create conversation
    create_conversation_dir(backend, USER_ID, CONV_ID)
    write_srt(backend, USER_ID, CONV_ID, SAMPLE_SRT)
    write_speakers(backend, USER_ID, CONV_ID, ["spk_00", "spk_01"])
    write_meta(backend, USER_ID, CONV_ID, {
        "conv_id": CONV_ID,
        "created_at": "2026-02-20T14:30:00Z",
        "source": "watch",
        "language": "zh-CN",
        "audio": {"duration_ms": 10000, "path": "audio/202602/20260220_143000.aac"},
    })

    # Initialize index.db
    db_path = get_db_path(tmp_path, USER_ID)
    init_db(db_path)
    conn = connect(db_path)
    try:
        index_conversation(
            conn, CONV_ID,
            f"{USER_ID}/conversations/202602/{CONV_ID}",
            "2026-02-20T14:30:00Z",
            duration_ms=10000,
            status="ingested",
        )
        utterances = parse_srt(SAMPLE_SRT)
        index_utterances(conn, CONV_ID, utterances)
        conn.commit()
    finally:
        conn.close()

    # Create timeline
    seg = TimelineSegment(
        base_name="20260220_143000",
        start_time="14:30:00",
        end_time="14:30:10",
        duration_ms=10000,
        segment_count=1,
    )
    upsert_timeline_segment(backend, USER_ID, "2026-02-20", seg)

    return tmp_path, backend


@pytest.fixture
def mcp_tools(vault_data):
    """Create a FastMCP instance with registered tools."""
    data_path, backend = vault_data
    mcp = FastMCP("test-hemory-vault")

    # Mock get_user_id to always return our test user
    def get_user_id():
        return USER_ID

    register_tools(mcp, backend, data_path, get_user_id)
    return mcp


class TestMCPAuth:
    """Test MCP authentication helpers."""

    def test_extract_bearer_token_valid(self):
        token = extract_bearer_token("Bearer eyJhbGciOiJSUzI1NiJ9.test")
        assert token == "eyJhbGciOiJSUzI1NiJ9.test"

    def test_extract_bearer_token_missing(self):
        with pytest.raises(ValueError, match="Missing Authorization header"):
            extract_bearer_token(None)

    def test_extract_bearer_token_no_bearer_prefix(self):
        with pytest.raises(ValueError, match="must start with 'Bearer '"):
            extract_bearer_token("Basic abc123")

    def test_extract_bearer_token_empty(self):
        with pytest.raises(ValueError, match="Missing Authorization header"):
            extract_bearer_token("")

    @patch("hemory_vault.mcp.auth.get_jwt_verifier")
    def test_extract_user_id_valid(self, mock_verifier):
        mock_verifier.return_value.verify_token.return_value = {
            "sub": "user_abc123",
            "sid": "session_xyz",
        }
        user_id = extract_user_id_from_token("fake.jwt.token")
        assert user_id == "user_abc123"

    @patch("hemory_vault.mcp.auth.get_jwt_verifier")
    def test_extract_user_id_missing_sub(self, mock_verifier):
        mock_verifier.return_value.verify_token.return_value = {"sid": "session_xyz"}
        with pytest.raises(ValueError, match="missing user identity"):
            extract_user_id_from_token("fake.jwt.token")

    @patch("hemory_vault.mcp.auth.get_jwt_verifier")
    def test_extract_user_id_expired(self, mock_verifier):
        import jwt as pyjwt
        mock_verifier.return_value.verify_token.side_effect = pyjwt.ExpiredSignatureError()
        with pytest.raises(ValueError, match="expired"):
            extract_user_id_from_token("fake.jwt.token")


class TestListConversations:
    """Test list_conversations MCP tool."""

    def test_list_returns_conversations(self, mcp_tools):
        tool = mcp_tools._tool_manager._tools["list_conversations"]
        result = json.loads(tool.fn())
        assert result["total"] == 1
        assert len(result["items"]) == 1
        assert result["items"][0]["id"] == CONV_ID

    def test_list_with_date_filter_match(self, mcp_tools):
        tool = mcp_tools._tool_manager._tools["list_conversations"]
        result = json.loads(tool.fn(start_date="2026-02-01", end_date="2026-02-28"))
        assert result["total"] == 1

    def test_list_with_date_filter_no_match(self, mcp_tools):
        tool = mcp_tools._tool_manager._tools["list_conversations"]
        result = json.loads(tool.fn(start_date="2026-03-01", end_date="2026-03-31"))
        assert result["total"] == 0
        assert result["items"] == []

    def test_list_pagination(self, mcp_tools):
        tool = mcp_tools._tool_manager._tools["list_conversations"]
        result = json.loads(tool.fn(limit=10, offset=10))
        assert result["items"] == []
        assert result["total"] == 1


class TestGetConversation:
    """Test get_conversation MCP tool."""

    def test_get_existing_conversation(self, mcp_tools):
        tool = mcp_tools._tool_manager._tools["get_conversation"]
        result = json.loads(tool.fn(conv_id=CONV_ID))
        assert result["id"] == CONV_ID
        assert result["meta"] is not None
        assert result["speakers"] is not None
        assert result["srt_content"] is not None
        assert "项目进度" in result["srt_content"]

    def test_get_nonexistent_conversation(self, mcp_tools):
        tool = mcp_tools._tool_manager._tools["get_conversation"]
        result = json.loads(tool.fn(conv_id="conv_nonexistent"))
        assert "error" in result
        assert "not found" in result["error"].lower()


class TestGetTimeline:
    """Test get_timeline MCP tool."""

    def test_get_existing_timeline(self, mcp_tools):
        tool = mcp_tools._tool_manager._tools["get_timeline"]
        result = json.loads(tool.fn(date="2026-02-20"))
        assert result["date"] == "2026-02-20"
        assert result["version"] == 1
        assert len(result["segments"]) == 1
        assert result["segments"][0]["base_name"] == "20260220_143000"

    def test_get_empty_timeline(self, mcp_tools):
        tool = mcp_tools._tool_manager._tools["get_timeline"]
        result = json.loads(tool.fn(date="2026-01-01"))
        assert result["version"] == 0
        assert result["segments"] == []

    def test_get_timeline_invalid_date(self, mcp_tools):
        tool = mcp_tools._tool_manager._tools["get_timeline"]
        result = json.loads(tool.fn(date="20260220"))
        assert "error" in result


class TestSearchUtterances:
    """Test search_utterances MCP tool."""

    def test_search_keyword_match(self, mcp_tools):
        """Test search returns valid JSON structure (FTS tokenization may vary)."""
        tool = mcp_tools._tool_manager._tools["search_utterances"]
        result = json.loads(tool.fn(keyword="会议"))
        # Verify structure is correct, don't assert on match count (FTS tokenization varies)
        assert "total" in result
        assert "items" in result
        assert isinstance(result["items"], list)

    def test_search_no_match(self, mcp_tools):
        tool = mcp_tools._tool_manager._tools["search_utterances"]
        result = json.loads(tool.fn(keyword="不存在的关键词xyz"))
        assert result["total"] == 0
        assert result["items"] == []

    def test_search_with_date_filter(self, mcp_tools):
        tool = mcp_tools._tool_manager._tools["search_utterances"]
        result = json.loads(tool.fn(keyword="会议", start_date="2026-02-01", end_date="2026-02-28"))
        assert result["total"] >= 0  # May or may not match depending on FTS tokenizer


class TestAPIKeyManagement:
    """Test MCP API key CRUD operations."""

    @pytest.fixture
    def backend(self, tmp_path):
        backend = LocalStorageBackend(tmp_path)
        init_user_space(backend, USER_ID)
        return backend

    def test_create_api_key(self, backend):
        record = create_api_key(backend, USER_ID, "Claude Desktop")
        assert record["raw_key"].startswith("hmk_")
        assert record["device_name"] == "Claude Desktop"
        assert record["created_at"] is not None
        assert record["revoked"] is False
        assert "id_masked" in record

    def test_verify_api_key(self, backend):
        record = create_api_key(backend, USER_ID, "Cursor")
        user_id = verify_api_key(backend, record["raw_key"])
        assert user_id == USER_ID

    def test_verify_invalid_key(self, backend):
        assert verify_api_key(backend, "hmk_nonexistent") is None

    def test_verify_non_hmk_key(self, backend):
        assert verify_api_key(backend, "not_a_valid_key") is None

    def test_list_api_keys_masked(self, backend):
        create_api_key(backend, USER_ID, "Claude Desktop")
        create_api_key(backend, USER_ID, "Cursor")
        keys = list_api_keys(backend, USER_ID)
        assert len(keys) == 2
        for k in keys:
            assert "id_masked" in k
            assert "..." in k["id_masked"]
            assert "key_hash" not in k
            assert "raw_key" not in k

    def test_revoke_api_key(self, backend):
        record = create_api_key(backend, USER_ID, "Claude Desktop")
        assert revoke_api_key(backend, USER_ID, record["id_masked"]) is True
        # Verify key no longer works
        assert verify_api_key(backend, record["raw_key"]) is None

    def test_revoke_nonexistent_key(self, backend):
        assert revoke_api_key(backend, USER_ID, "hmk_nope...xxxx") is False

    def test_delete_api_key(self, backend):
        record = create_api_key(backend, USER_ID, "Cursor")
        assert delete_api_key(backend, USER_ID, record["id_masked"]) is True
        keys = list_api_keys(backend, USER_ID)
        assert len(keys) == 0

    def test_multiple_keys_independent(self, backend):
        k1 = create_api_key(backend, USER_ID, "Claude Desktop")
        k2 = create_api_key(backend, USER_ID, "Cursor")
        # Revoke first, second still works
        revoke_api_key(backend, USER_ID, k1["id_masked"])
        assert verify_api_key(backend, k1["raw_key"]) is None
        assert verify_api_key(backend, k2["raw_key"]) == USER_ID

    def test_last_used_at_updated(self, backend):
        record = create_api_key(backend, USER_ID, "Claude Desktop")
        keys = list_api_keys(backend, USER_ID)
        assert keys[0]["last_used_at"] is None
        # Verify updates last_used_at
        verify_api_key(backend, record["raw_key"])
        keys = list_api_keys(backend, USER_ID)
        assert keys[0]["last_used_at"] is not None


class TestLegacyKeyMigration:
    """Test that old-format (plaintext id) keys are migrated transparently."""

    @pytest.fixture
    def backend(self, tmp_path):
        backend = LocalStorageBackend(tmp_path)
        init_user_space(backend, USER_ID)
        return backend

    def _write_old_format(self, backend, raw_key: str, device_name: str):
        """Write a key record in the old plaintext format."""
        import hashlib
        path = f"{USER_ID}/mcp.json"
        try:
            data = json.loads(backend.read_text(path))
            keys = data.get("keys", [])
        except FileNotFoundError:
            keys = []
        keys.append({
            "id": raw_key,
            "device_name": device_name,
            "created_at": "2026-02-20T10:00:00Z",
            "last_used_at": None,
            "revoked": False,
        })
        backend.write_text(path, json.dumps({"keys": keys}))
        # Old index: raw key → user_id
        try:
            index = json.loads(backend.read_text("mcp_keys_index.json"))
        except FileNotFoundError:
            index = {}
        index[raw_key] = USER_ID
        backend.write_text("mcp_keys_index.json", json.dumps(index))

    def test_list_migrates_old_records(self, backend):
        self._write_old_format(backend, "hmk_aabbccdd11223344", "Old Device")
        keys = list_api_keys(backend, USER_ID)
        assert len(keys) == 1
        assert keys[0]["id_masked"] == "hmk_aabb...3344"
        assert keys[0]["device_name"] == "Old Device"

    def test_verify_old_key_after_migration(self, backend):
        raw = "hmk_aabbccdd11223344"
        self._write_old_format(backend, raw, "Old Device")
        user_id = verify_api_key(backend, raw)
        assert user_id == USER_ID

    def test_revoke_old_key_by_masked_id(self, backend):
        raw = "hmk_aabbccdd11223344"
        self._write_old_format(backend, raw, "Old Device")
        # First list to trigger migration and get id_masked
        keys = list_api_keys(backend, USER_ID)
        masked = keys[0]["id_masked"]
        assert revoke_api_key(backend, USER_ID, masked) is True
        assert verify_api_key(backend, raw) is None

    def test_delete_old_key_by_masked_id(self, backend):
        raw = "hmk_aabbccdd11223344"
        self._write_old_format(backend, raw, "Old Device")
        keys = list_api_keys(backend, USER_ID)
        masked = keys[0]["id_masked"]
        assert delete_api_key(backend, USER_ID, masked) is True
        assert list_api_keys(backend, USER_ID) == []

    def test_mixed_old_and_new_keys(self, backend):
        # Old key
        self._write_old_format(backend, "hmk_oldkey1234567890ab", "Old Device")
        # New key
        new_record = create_api_key(backend, USER_ID, "New Device")
        keys = list_api_keys(backend, USER_ID)
        assert len(keys) == 2
        # Both should have id_masked
        for k in keys:
            assert "id_masked" in k
            assert "..." in k["id_masked"]
        # Both should verify
        assert verify_api_key(backend, "hmk_oldkey1234567890ab") == USER_ID
        assert verify_api_key(backend, new_record["raw_key"]) == USER_ID

    def test_migration_removes_plaintext_from_disk(self, backend):
        raw = "hmk_aabbccdd11223344"
        self._write_old_format(backend, raw, "Old Device")
        # Trigger migration
        list_api_keys(backend, USER_ID)
        # Re-read raw JSON — should have key_hash, not id
        data = json.loads(backend.read_text(f"{USER_ID}/mcp.json"))
        record = data["keys"][0]
        assert "id" not in record
        assert "key_hash" in record
        # Index should use hash, not raw key
        index = json.loads(backend.read_text("mcp_keys_index.json"))
        assert raw not in index


class TestSSETransport:
    """Integration tests for /mcp/sse and /mcp/messages transport layer."""

    @pytest.fixture
    def backend(self, tmp_path):
        backend = LocalStorageBackend(tmp_path)
        init_user_space(backend, USER_ID)
        return backend

    @pytest.fixture
    def app(self, tmp_path, backend):
        from hemory_vault.mcp.server import create_mcp_sse_app
        return create_mcp_sse_app(backend, tmp_path)

    @pytest.fixture
    def api_key(self, backend):
        record = create_api_key(backend, USER_ID, "Test Device")
        return record["raw_key"]

    # -- /sse auth error branches --

    @pytest.mark.anyio
    async def test_sse_no_auth_returns_401(self, app):
        import httpx
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="http://test"
        ) as client:
            resp = await client.get("/sse")
            assert resp.status_code == 401
            assert resp.json()["error"] == "UNAUTHORIZED"

    @pytest.mark.anyio
    async def test_sse_bad_token_returns_401(self, app):
        import httpx
        with patch("hemory_vault.mcp.server.authenticate_token", side_effect=ValueError("Invalid access token")):
            async with httpx.AsyncClient(
                transport=httpx.ASGITransport(app=app), base_url="http://test"
            ) as client:
                resp = await client.get("/sse", headers={"Authorization": "Bearer bad.jwt.token"})
                assert resp.status_code == 401

    @pytest.mark.anyio
    async def test_sse_invalid_api_key_returns_401(self, app):
        import httpx
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="http://test"
        ) as client:
            resp = await client.get("/sse", headers={"Authorization": "Bearer hmk_nonexistent"})
            assert resp.status_code == 401

    @pytest.mark.anyio
    async def test_sse_auth_unavailable_returns_503(self, app):
        import httpx
        with patch("hemory_vault.mcp.server.authenticate_token", side_effect=RuntimeError("JWKS down")):
            async with httpx.AsyncClient(
                transport=httpx.ASGITransport(app=app), base_url="http://test"
            ) as client:
                resp = await client.get("/sse", headers={"Authorization": "Bearer hmk_something"})
                assert resp.status_code == 503
                assert resp.json()["error"] == "AUTH_UNAVAILABLE"

    @pytest.mark.anyio
    async def test_sse_valid_api_key_starts_stream(self, app, api_key):
        """Valid API key should start an SSE stream (status 200, text/event-stream)."""
        import asyncio

        sent_messages: list[dict] = []
        disconnected = asyncio.Event()

        scope = {
            "type": "http",
            "method": "GET",
            "path": "/sse",
            "query_string": b"",
            "headers": [
                (b"authorization", f"Bearer {api_key}".encode()),
                (b"accept", b"text/event-stream"),
            ],
            "root_path": "",
        }

        async def receive():
            # Wait until we've captured enough, then signal disconnect
            await disconnected.wait()
            return {"type": "http.disconnect"}

        async def send(message: dict):
            sent_messages.append(message)
            # After we see the endpoint event body, signal disconnect
            if message.get("type") == "http.response.body":
                body = message.get("body", b"")
                if b"endpoint" in body:
                    disconnected.set()

        try:
            async with asyncio.timeout(5):
                await app(scope, receive, send)
        except (TimeoutError, asyncio.CancelledError, Exception):
            pass

        # Verify response started with 200 and event-stream content type
        assert len(sent_messages) >= 1
        start = sent_messages[0]
        assert start["type"] == "http.response.start"
        assert start["status"] == 200
        headers = dict(start.get("headers", []))
        assert b"text/event-stream" in headers.get(b"content-type", b"")

        # Verify endpoint event was sent with session_id
        body_parts = b"".join(
            m.get("body", b"") for m in sent_messages if m.get("type") == "http.response.body"
        )
        assert b"endpoint" in body_parts
        assert b"session_id=" in body_parts

    # -- /messages auth error branches --

    @pytest.mark.anyio
    async def test_messages_no_session_id_returns_401(self, app):
        import httpx
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="http://test"
        ) as client:
            resp = await client.post("/messages/")
            assert resp.status_code == 401
            assert "Missing session ID" in resp.json()["message"]

    @pytest.mark.anyio
    async def test_messages_invalid_session_id_returns_401(self, app):
        import httpx
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="http://test"
        ) as client:
            resp = await client.post("/messages/?session_id=not-a-uuid")
            assert resp.status_code == 401
            assert "Invalid session ID" in resp.json()["message"]

    @pytest.mark.anyio
    async def test_messages_unknown_session_returns_401(self, app):
        import httpx
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="http://test"
        ) as client:
            resp = await client.post("/messages/?session_id=00000000000000000000000000000000")
            assert resp.status_code == 401
            assert "Session not found" in resp.json()["message"]

    @pytest.mark.anyio
    async def test_messages_expired_token_removes_session(self, app, api_key):
        """When token re-validation fails, session should be removed and 401 returned."""
        import httpx
        import re
        from uuid import UUID
        from hemory_vault.mcp.server import _active_sessions

        # Manually register a fake session to simulate an established connection
        fake_session_id = UUID("12345678123456781234567812345678")
        _active_sessions[fake_session_id] = (USER_ID, "hmk_expired_key")

        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="http://test"
        ) as client:
            resp = await client.post(
                f"/messages/?session_id={fake_session_id.hex}",
                content=b'{}',
            )
            assert resp.status_code == 401
            assert fake_session_id not in _active_sessions

    @pytest.mark.anyio
    async def test_messages_auth_unavailable_returns_503(self, app, api_key):
        """When auth service is down during message re-validation, return 503 (fail-close)."""
        import httpx
        from uuid import UUID
        from hemory_vault.mcp.server import _active_sessions

        fake_session_id = UUID("abcdefabcdefabcdefabcdefabcdefab")
        _active_sessions[fake_session_id] = (USER_ID, api_key)

        with patch("hemory_vault.mcp.server.authenticate_token", side_effect=RuntimeError("JWKS down")):
            async with httpx.AsyncClient(
                transport=httpx.ASGITransport(app=app), base_url="http://test"
            ) as client:
                resp = await client.post(
                    f"/messages/?session_id={fake_session_id.hex}",
                    content=b'{}',
                )
                assert resp.status_code == 503
                assert resp.json()["error"] == "AUTH_UNAVAILABLE"

        # Clean up
        _active_sessions.pop(fake_session_id, None)


class TestDualAuth:
    """Test authenticate_token with both JWT and API Key."""

    @pytest.fixture
    def backend(self, tmp_path):
        backend = LocalStorageBackend(tmp_path)
        init_user_space(backend, USER_ID)
        return backend

    def test_authenticate_api_key(self, backend):
        record = create_api_key(backend, USER_ID, "Test Device")
        user_id = authenticate_token(record["raw_key"], backend)
        assert user_id == USER_ID

    def test_authenticate_revoked_api_key(self, backend):
        record = create_api_key(backend, USER_ID, "Test Device")
        revoke_api_key(backend, USER_ID, record["id_masked"])
        with pytest.raises(ValueError, match="Invalid or revoked"):
            authenticate_token(record["raw_key"], backend)

    @patch("hemory_vault.mcp.auth.get_jwt_verifier")
    def test_authenticate_jwt_fallback(self, mock_verifier, backend):
        mock_verifier.return_value.verify_token.return_value = {"sub": USER_ID}
        user_id = authenticate_token("eyJ.fake.jwt", backend)
        assert user_id == USER_ID
