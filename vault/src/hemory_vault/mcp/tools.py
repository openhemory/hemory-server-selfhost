"""MCP Tools — Hemory Vault data query tools exposed via MCP protocol.

Each tool maps to an existing query function in core_data or timeline modules.
Tools receive user_id from the MCP server's auth context (set per-connection).
"""

from __future__ import annotations

import json
import logging
from datetime import datetime
from pathlib import Path
from typing import Any, Optional

from mcp.server.fastmcp import FastMCP

from hemory_vault.core_data import queries, search
from hemory_vault.core_data.filesystem import read_timeline
from hemory_vault.shared.storage.backend import StorageBackend
from hemory_vault.shared.storage.index import connect, get_db_path

logger = logging.getLogger("hemory_vault.mcp.tools")

DATE_FORMAT = "%Y-%m-%d"


def _validate_date(date_str: str) -> str:
    """Validate date string format YYYY-MM-DD."""
    try:
        datetime.strptime(date_str, DATE_FORMAT)
    except ValueError:
        raise ValueError(f"Invalid date format: {date_str}. Expected YYYY-MM-DD")
    return date_str


def register_tools(
    mcp: FastMCP,
    backend: StorageBackend,
    vault_data_path: Path,
    get_user_id: Any,
) -> None:
    """Register all MCP tools on the FastMCP instance.

    Args:
        mcp: FastMCP server instance.
        backend: Storage backend for file access.
        vault_data_path: Root path for vault data.
        get_user_id: Callable that returns the current user_id from request context.
    """

    @mcp.tool(
        name="list_conversations",
        description="列出用户的对话记录。支持按时间范围过滤和分页。",
    )
    def list_conversations(
        start_date: Optional[str] = None,
        end_date: Optional[str] = None,
        limit: int = 20,
        offset: int = 0,
    ) -> str:
        """List conversations with optional date filtering and pagination."""
        user_id = get_user_id()

        if start_date:
            _validate_date(start_date)
        if end_date:
            _validate_date(end_date)

        db_path = get_db_path(vault_data_path, user_id)
        if not db_path.exists():
            return json.dumps({"items": [], "total": 0, "limit": limit, "offset": offset})

        conn = connect(db_path)
        try:
            result = queries.list_conversations(
                conn, limit=limit, offset=offset,
                start_date=start_date, end_date=end_date,
            )
            return json.dumps(result, ensure_ascii=False, default=str)
        finally:
            conn.close()

    @mcp.tool(
        name="get_conversation",
        description="获取指定对话的完整详情，包括元数据、说话人信息、摘要和转写内容。",
    )
    def get_conversation(conv_id: str) -> str:
        """Get full conversation details including meta, speakers, summary, and SRT content."""
        user_id = get_user_id()

        db_path = get_db_path(vault_data_path, user_id)
        if not db_path.exists():
            return json.dumps({"error": "Conversation not found"})

        conn = connect(db_path)
        try:
            result = queries.get_conversation(conn, backend, user_id, conv_id)
            if result is None:
                return json.dumps({"error": "Conversation not found"})

            # Add SRT content if available
            from hemory_vault.core_data.filesystem import conv_dir_path
            srt_path = f"{conv_dir_path(user_id, conv_id)}/conv.srt"
            if backend.exists(srt_path):
                result["srt_content"] = backend.read_text(srt_path)
            else:
                result["srt_content"] = None

            return json.dumps(result, ensure_ascii=False, default=str)
        finally:
            conn.close()

    @mcp.tool(
        name="get_timeline",
        description="获取指定日期的时间线数据，包含当天的录音 segments 信息。",
    )
    def get_timeline(date: str) -> str:
        """Get timeline data for a specific date (YYYY-MM-DD format)."""
        user_id = get_user_id()

        try:
            _validate_date(date)
        except ValueError as e:
            return json.dumps({"error": str(e)})

        data = read_timeline(backend, user_id, date)
        if data is None:
            return json.dumps({
                "date": date, "version": 0, "updated_at": None, "segments": [],
            })

        return json.dumps(data, ensure_ascii=False, default=str)

    @mcp.tool(
        name="search_utterances",
        description="全文搜索用户的对话内容。支持关键词、时间范围、说话人过滤和上下文窗口。",
    )
    def search_utterances(
        keyword: str,
        start_date: Optional[str] = None,
        end_date: Optional[str] = None,
        speaker: Optional[str] = None,
        context_window: int = 0,
        limit: int = 20,
    ) -> str:
        """Search utterances using full-text search with optional filters."""
        user_id = get_user_id()

        if start_date:
            _validate_date(start_date)
        if end_date:
            _validate_date(end_date)

        db_path = get_db_path(vault_data_path, user_id)
        if not db_path.exists():
            return json.dumps({"items": [], "total": 0, "limit": limit, "offset": 0})

        conn = connect(db_path)
        try:
            result = search.search_utterances(
                conn,
                keyword=keyword,
                start_date=start_date,
                end_date=end_date,
                speaker=speaker,
                context_window=context_window,
                limit=limit,
            )
            return json.dumps(result, ensure_ascii=False, default=str)
        finally:
            conn.close()
