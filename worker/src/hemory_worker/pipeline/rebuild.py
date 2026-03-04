"""Timeline rebuild API for Worker.

Provides endpoints to trigger Vault timeline rebuild for a user's
single day or full timeline.
"""

from __future__ import annotations

import logging
import re
from typing import Optional

import httpx
from fastapi import APIRouter, Depends, HTTPException

logger = logging.getLogger(__name__)

DATE_FORMAT_PATTERN = re.compile(r"^\d{4}-\d{2}-\d{2}$")


def create_rebuild_router(vault_url: str, vault_secret: str) -> APIRouter:
    """Create timeline rebuild API router.

    Args:
        vault_url: Vault base URL.
        vault_secret: Shared secret for Vault auth.

    Returns:
        FastAPI APIRouter with rebuild endpoints.
    """
    router = APIRouter(prefix="/timeline/rebuild", tags=["timeline-rebuild"])

    def _build_headers() -> dict[str, str]:
        headers = {"Content-Type": "application/json"}
        if vault_secret:
            headers["X-Ingest-Secret"] = vault_secret
        return headers

    @router.post("/{user_id}/{date}", status_code=202)
    async def rebuild_day(user_id: str, date: str) -> dict:
        """Trigger Vault to rebuild timeline for a specific date.

        Args:
            user_id: User identifier.
            date: Date string (YYYY-MM-DD).
        """
        if not DATE_FORMAT_PATTERN.match(date):
            raise HTTPException(status_code=422, detail=f"Invalid date format: {date}. Expected YYYY-MM-DD")

        try:
            async with httpx.AsyncClient(
                timeout=httpx.Timeout(30.0),
                trust_env=False,
            ) as client:
                resp = await client.post(
                    f"{vault_url}/timeline/rebuild",
                    json={"user_id": user_id, "date": date},
                    headers=_build_headers(),
                )

            if resp.status_code == 202:
                return {"message": f"Rebuild started for {user_id}/{date}"}
            else:
                logger.error(f"Vault rebuild failed: status={resp.status_code}, body={resp.text}")
                raise HTTPException(status_code=resp.status_code, detail=resp.text)

        except httpx.HTTPError as e:
            logger.error(f"Vault rebuild request failed: {e}")
            raise HTTPException(status_code=502, detail=f"Vault communication error: {e}")

    @router.post("/{user_id}", status_code=202)
    async def rebuild_full(user_id: str) -> dict:
        """Trigger Vault to rebuild all timelines for a user.

        Args:
            user_id: User identifier.
        """
        try:
            async with httpx.AsyncClient(
                timeout=httpx.Timeout(30.0),
                trust_env=False,
            ) as client:
                resp = await client.post(
                    f"{vault_url}/timeline/rebuild",
                    json={"user_id": user_id},
                    headers=_build_headers(),
                )

            if resp.status_code == 202:
                return {"message": f"Full rebuild started for {user_id}"}
            else:
                logger.error(f"Vault full rebuild failed: status={resp.status_code}, body={resp.text}")
                raise HTTPException(status_code=resp.status_code, detail=resp.text)

        except httpx.HTTPError as e:
            logger.error(f"Vault full rebuild request failed: {e}")
            raise HTTPException(status_code=502, detail=f"Vault communication error: {e}")

    return router
