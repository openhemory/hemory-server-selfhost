"""User config API — read/write per-user config.json in vault."""

from __future__ import annotations

import json
import logging

from fastapi import APIRouter, Depends, HTTPException, Request

from hemory_vault.shared.storage.backend import StorageBackend

logger = logging.getLogger(__name__)

DEFAULT_CONFIG = {"default_wake_hour": 7}


def create_user_config_router(backend: StorageBackend, auth, extract_auth_user_id) -> APIRouter:
    router = APIRouter(prefix="/api/v1/user", tags=["user-config"])

    def _config_path(user_id: str) -> str:
        return f"{user_id}/config.json"

    @router.get("/config")
    async def get_config(
        auth_user_id=Depends(auth),
        request: Request = None,
    ) -> dict:
        user_id = extract_auth_user_id(auth_user_id)
        if user_id is None:
            raise HTTPException(status_code=401, detail="Authentication required")

        path = _config_path(user_id)
        if not backend.exists(path):
            return dict(DEFAULT_CONFIG)

        try:
            data = json.loads(backend.read_text(path))
            return data
        except Exception as e:
            logger.warning("Failed to read config for user %s: %s", user_id, e)
            return dict(DEFAULT_CONFIG)

    @router.put("/config")
    async def put_config(
        body: dict,
        auth_user_id=Depends(auth),
        request: Request = None,
    ) -> dict:
        user_id = extract_auth_user_id(auth_user_id)
        if user_id is None:
            raise HTTPException(status_code=401, detail="Authentication required")

        path = _config_path(user_id)

        # Merge with existing config
        existing = dict(DEFAULT_CONFIG)
        if backend.exists(path):
            try:
                existing = json.loads(backend.read_text(path))
            except Exception:
                pass

        existing.update(body)
        backend.write_text(path, json.dumps(existing, ensure_ascii=False, indent=2))
        logger.info("Updated config for user %s: %s", user_id, list(body.keys()))
        return existing

    return router
