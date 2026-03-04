"""Tests for Worker timeline rebuild API."""

from __future__ import annotations

import pytest
from unittest.mock import AsyncMock, patch

from fastapi import FastAPI
from fastapi.testclient import TestClient

from hemory_worker.pipeline.rebuild import create_rebuild_router


@pytest.fixture
def client():
    app = FastAPI()
    router = create_rebuild_router(
        vault_url="http://localhost:8034",
        vault_secret="test_secret",
    )
    app.include_router(router)
    return TestClient(app)


class TestRebuildDay:
    def test_rebuild_day_success(self, client) -> None:
        mock_resp = AsyncMock()
        mock_resp.status_code = 202
        mock_resp.text = '{"message": "ok"}'

        with patch("hemory_worker.pipeline.rebuild.httpx.AsyncClient") as mock_cls:
            mock_client = AsyncMock()
            mock_client.post = AsyncMock(return_value=mock_resp)
            mock_client.__aenter__ = AsyncMock(return_value=mock_client)
            mock_client.__aexit__ = AsyncMock(return_value=False)
            mock_cls.return_value = mock_client

            resp = client.post("/timeline/rebuild/user_abc/2026-02-22")
            assert resp.status_code == 202
            assert "user_abc/2026-02-22" in resp.json()["message"]
            assert mock_cls.call_args is not None
            assert mock_cls.call_args.kwargs["trust_env"] is False

    def test_rebuild_day_invalid_date(self, client) -> None:
        resp = client.post("/timeline/rebuild/user_abc/20260222")
        assert resp.status_code == 422

    def test_rebuild_day_vault_error(self, client) -> None:
        mock_resp = AsyncMock()
        mock_resp.status_code = 500
        mock_resp.text = "Internal Server Error"

        with patch("hemory_worker.pipeline.rebuild.httpx.AsyncClient") as mock_cls:
            mock_client = AsyncMock()
            mock_client.post = AsyncMock(return_value=mock_resp)
            mock_client.__aenter__ = AsyncMock(return_value=mock_client)
            mock_client.__aexit__ = AsyncMock(return_value=False)
            mock_cls.return_value = mock_client

            resp = client.post("/timeline/rebuild/user_abc/2026-02-22")
            assert resp.status_code == 500


class TestRebuildFull:
    def test_rebuild_full_success(self, client) -> None:
        mock_resp = AsyncMock()
        mock_resp.status_code = 202
        mock_resp.text = '{"message": "ok"}'

        with patch("hemory_worker.pipeline.rebuild.httpx.AsyncClient") as mock_cls:
            mock_client = AsyncMock()
            mock_client.post = AsyncMock(return_value=mock_resp)
            mock_client.__aenter__ = AsyncMock(return_value=mock_client)
            mock_client.__aexit__ = AsyncMock(return_value=False)
            mock_cls.return_value = mock_client

            resp = client.post("/timeline/rebuild/user_abc")
            assert resp.status_code == 202
            assert "Full rebuild" in resp.json()["message"]

    def test_rebuild_full_vault_error(self, client) -> None:
        mock_resp = AsyncMock()
        mock_resp.status_code = 500
        mock_resp.text = "Internal Server Error"

        with patch("hemory_worker.pipeline.rebuild.httpx.AsyncClient") as mock_cls:
            mock_client = AsyncMock()
            mock_client.post = AsyncMock(return_value=mock_resp)
            mock_client.__aenter__ = AsyncMock(return_value=mock_client)
            mock_client.__aexit__ = AsyncMock(return_value=False)
            mock_cls.return_value = mock_client

            resp = client.post("/timeline/rebuild/user_abc")
            assert resp.status_code == 500
