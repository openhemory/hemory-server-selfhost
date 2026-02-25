"""MCP API Key management REST endpoints.

Provides endpoints for creating, listing, and revoking device-specific MCP API keys.
All endpoints require JWT authentication (user must be logged in via iOS app).
"""

from __future__ import annotations

from typing import Callable

from fastapi import APIRouter, Depends, HTTPException, Request, status
from fastapi.responses import JSONResponse

from hemory_vault.mcp.keys import create_api_key, delete_api_key, list_api_keys, revoke_api_key
from hemory_vault.shared.storage.backend import StorageBackend


def _require_user_id(user_id: str | None) -> str:
    """Enforce that a valid user_id is present (JWT auth only, reject anonymous/shared-secret)."""
    if not user_id:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={"error": "JWT_REQUIRED", "message": "MCP key management requires JWT authentication"},
        )
    return user_id


def create_mcp_keys_router(
    backend: StorageBackend,
    auth: Callable,
    extract_user_id: Callable,
) -> APIRouter:
    """Create router for MCP API key management.

    Args:
        backend: Storage backend.
        auth: Auth dependency (JWT).
        extract_user_id: Function to extract user_id from request.
    """
    router = APIRouter(prefix="/mcp/keys", tags=["mcp"])

    @router.post("")
    async def create_key(request: Request, auth_result=Depends(auth)):
        """Create a new MCP API key for a device."""
        user_id = _require_user_id(extract_user_id(auth_result))
        body = await request.json()
        device_name = body.get("device_name", "").strip()
        if not device_name:
            return JSONResponse(status_code=422, content={"error": "device_name is required"})

        record = create_api_key(backend, user_id, device_name)
        return {
            "id": record["raw_key"],
            "device_name": record["device_name"],
            "created_at": record["created_at"],
        }

    @router.get("")
    async def list_keys(request: Request, auth_result=Depends(auth)):
        """List all MCP API keys for the authenticated user (keys masked)."""
        user_id = _require_user_id(extract_user_id(auth_result))
        keys = list_api_keys(backend, user_id)
        return {"keys": keys}

    @router.delete("/{key_id:path}")
    async def revoke_key(key_id: str, request: Request, auth_result=Depends(auth)):
        """Revoke an MCP API key by its masked id."""
        user_id = _require_user_id(extract_user_id(auth_result))
        if revoke_api_key(backend, user_id, key_id):
            return {"status": "revoked"}
        return JSONResponse(status_code=404, content={"error": "Key not found"})

    return router
