"""MCP Server — Hemory Vault MCP protocol server with SSE transport.

Creates a Starlette ASGI app that handles SSE connections for MCP clients.
Authentication is done via JWT Bearer token in the Authorization header.
Continuous auth is enforced on every POST message via session-token binding.
"""

from __future__ import annotations

import logging
import re
from contextvars import ContextVar
from pathlib import Path
from typing import Optional
from uuid import UUID

from mcp.server.fastmcp import FastMCP
from mcp.server.sse import SseServerTransport
from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import JSONResponse
from starlette.routing import Route
from starlette.types import Receive, Scope, Send

from hemory_vault.mcp.auth import authenticate_token, extract_bearer_token, extract_user_id_from_token
from hemory_vault.mcp.tools import register_tools
from hemory_vault.shared.storage.backend import StorageBackend

logger = logging.getLogger("hemory_vault.mcp.server")

_current_user_id: ContextVar[str] = ContextVar("mcp_current_user_id")

# Session store: session_id -> (user_id, token)
_active_sessions: dict[UUID, tuple[str, str]] = {}

# Regex to extract session_id from the SSE endpoint event data
_SESSION_ID_RE = re.compile(r"[?&]session_id=([0-9a-fA-F]+)")


def get_current_user_id() -> str:
    """Get the authenticated user_id for the current MCP connection.

    Called by MCP tools to determine which user's data to access.

    Raises:
        RuntimeError: If called outside of an authenticated MCP connection.
    """
    try:
        return _current_user_id.get()
    except LookupError:
        raise RuntimeError("No authenticated user in MCP context")


def create_mcp_sse_app(
    backend: StorageBackend,
    vault_data_path: Path,
) -> Starlette:
    """Create a Starlette ASGI app that serves MCP over SSE.

    The app handles:
    - GET /sse — SSE connection endpoint (requires Bearer token)
    - POST /messages/ — MCP message endpoint (used by SSE transport)

    Args:
        backend: Storage backend for data access.
        vault_data_path: Root path for vault data.

    Returns:
        Starlette ASGI app to be mounted on the main FastAPI app.
    """
    mcp = FastMCP("hemory-vault")

    # Register tools with user_id accessor
    register_tools(mcp, backend, vault_data_path, get_current_user_id)

    sse_transport = SseServerTransport("/messages/")

    class _SSEHandler:
        """ASGI app for SSE connections with JWT/API Key authentication.

        Starlette Route treats class instances as raw ASGI apps (calls
        ``__call__(scope, receive, send)``), avoiding the ``request_response``
        wrapper that would double-write the HTTP response.
        """

        async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
            request = Request(scope, receive, send)

            # Authenticate
            authorization = request.headers.get("authorization")
            try:
                token = extract_bearer_token(authorization)
                user_id = authenticate_token(token, backend)
            except ValueError as e:
                response = JSONResponse(
                    status_code=401,
                    content={"error": "UNAUTHORIZED", "message": str(e)},
                )
                await response(scope, receive, send)
                return
            except RuntimeError as e:
                response = JSONResponse(
                    status_code=503,
                    content={"error": "AUTH_UNAVAILABLE", "message": str(e)},
                )
                await response(scope, receive, send)
                return

            # Set user_id in context for this connection
            token_ctx = _current_user_id.set(user_id)
            session_id: Optional[UUID] = None

            async def intercept_send(message: dict) -> None:
                """Intercept ASGI send to capture session_id from the SSE endpoint event."""
                nonlocal session_id
                if session_id is None and message.get("type") == "http.response.body":
                    body = message.get("body", b"")
                    if isinstance(body, bytes):
                        body = body.decode("utf-8", errors="ignore")
                    m = _SESSION_ID_RE.search(body)
                    if m:
                        session_id = UUID(hex=m.group(1))
                        _active_sessions[session_id] = (user_id, token)
                        logger.info(
                            "MCP SSE session established: session_id=%s user_id=%s...",
                            session_id, user_id[:10],
                        )
                await send(message)

            try:
                async with sse_transport.connect_sse(
                    scope, receive, intercept_send,
                ) as streams:
                    await mcp._mcp_server.run(
                        streams[0],
                        streams[1],
                        mcp._mcp_server.create_initialization_options(),
                    )
            finally:
                if session_id and session_id in _active_sessions:
                    del _active_sessions[session_id]
                    logger.info("MCP SSE session closed: session_id=%s", session_id)
                _current_user_id.reset(token_ctx)

    class _MessageHandler:
        """ASGI app for MCP POST messages with per-message auth.

        Same rationale as ``_SSEHandler`` — must be a class so Starlette
        dispatches via raw ASGI instead of ``request_response``.
        """

        async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
            request = Request(scope, receive, send)

            # Extract session_id from query params
            session_id_str = (
                request.query_params.get("session_id")
                or request.query_params.get("sessionId")
            )

            if not session_id_str:
                logger.warning("MCP message received without session_id")
                response = JSONResponse(
                    status_code=401,
                    content={"error": "UNAUTHORIZED", "message": "Missing session ID"},
                )
                await response(scope, receive, send)
                return

            try:
                session_id = UUID(hex=session_id_str)
            except ValueError:
                logger.warning("MCP message received with invalid session_id: %s", session_id_str)
                response = JSONResponse(
                    status_code=401,
                    content={"error": "UNAUTHORIZED", "message": "Invalid session ID"},
                )
                await response(scope, receive, send)
                return

            # Verify session exists and token is still valid
            session_data = _active_sessions.get(session_id)
            if not session_data:
                logger.warning("MCP message for unknown session: %s", session_id)
                response = JSONResponse(
                    status_code=401,
                    content={"error": "UNAUTHORIZED", "message": "Session not found or expired"},
                )
                await response(scope, receive, send)
                return

            user_id, token = session_data

            # Re-validate token on each message (supports both JWT and API Key)
            try:
                verified_user_id = authenticate_token(token, backend)
                if verified_user_id != user_id:
                    logger.error("MCP session user_id mismatch: expected=%s got=%s",
                               user_id, verified_user_id)
                    del _active_sessions[session_id]
                    response = JSONResponse(
                        status_code=401,
                        content={"error": "UNAUTHORIZED", "message": "Session user mismatch"},
                    )
                    await response(scope, receive, send)
                    return
            except ValueError as e:
                logger.warning("MCP session token validation failed: %s", e)
                del _active_sessions[session_id]
                response = JSONResponse(
                    status_code=401,
                    content={"error": "UNAUTHORIZED", "message": str(e)},
                )
                await response(scope, receive, send)
                return
            except RuntimeError as e:
                # Fail-close — reject when auth service is unavailable
                logger.warning("MCP token re-validation unavailable, rejecting: %s", e)
                response = JSONResponse(
                    status_code=503,
                    content={"error": "AUTH_UNAVAILABLE", "message": "Authentication service temporarily unavailable"},
                )
                await response(scope, receive, send)
                return

            # Set user_id in context for this message
            token_ctx = _current_user_id.set(user_id)
            try:
                await sse_transport.handle_post_message(scope, receive, send)
            finally:
                _current_user_id.reset(token_ctx)

    app = Starlette(
        routes=[
            Route("/sse", endpoint=_SSEHandler()),
            Route("/messages/{path:path}", endpoint=_MessageHandler(), methods=["POST"]),
        ],
    )

    logger.info("MCP SSE server created with %d tools", len(mcp._tool_manager._tools))
    return app
