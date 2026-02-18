"""Unit tests for session_validator — structured result with REVOKED vs UNAVAILABLE."""

from __future__ import annotations

from unittest.mock import AsyncMock, MagicMock, patch

import httpx
import pytest

from hemory_vault.config import VaultConfig
from hemory_vault.shared.session_validator import (
    SessionStatus,
    SessionValidationResult,
    validate_session,
)


@pytest.fixture
def config_enabled() -> VaultConfig:
    """Config with session validation enabled."""
    return VaultConfig(
        session_validate_enabled=True,
        router_session_validate_url="http://router:8033/api/v1/auth/session/validate",
        router_service_token="test-service-token",
    )


@pytest.fixture
def config_disabled() -> VaultConfig:
    """Config with session validation disabled."""
    return VaultConfig(session_validate_enabled=False)


@pytest.fixture
def config_no_token() -> VaultConfig:
    """Config with session validation enabled but no service token."""
    return VaultConfig(
        session_validate_enabled=True,
        router_session_validate_url="http://router:8033/api/v1/auth/session/validate",
        router_service_token="",
    )


class TestValidateSessionDisabled:
    """When session_validate_enabled=False, always VALID."""

    @pytest.mark.asyncio
    async def test_disabled_returns_valid(self, config_disabled):
        result = await validate_session("some-sid", config_disabled)
        assert result.status == SessionStatus.VALID

    @pytest.mark.asyncio
    async def test_disabled_with_none_sid(self, config_disabled):
        result = await validate_session(None, config_disabled)
        assert result.status == SessionStatus.VALID


class TestValidateSessionMissingSid:
    """When sid is None and validation is enabled, reject with MISSING_SID."""

    @pytest.mark.asyncio
    async def test_none_sid_returns_missing_sid(self, config_enabled):
        result = await validate_session(None, config_enabled)
        assert result.status == SessionStatus.MISSING_SID
        assert "sid claim" in result.message.lower()


class TestValidateSessionNoServiceToken:
    """When service token is not configured, return UNAVAILABLE."""

    @pytest.mark.asyncio
    async def test_no_service_token_returns_unavailable(self, config_no_token):
        result = await validate_session("some-sid", config_no_token)
        assert result.status == SessionStatus.UNAVAILABLE


class TestValidateSessionRouterCallback:
    """Tests for actual Router callback scenarios."""

    @pytest.mark.asyncio
    async def test_valid_session(self, config_enabled):
        mock_response = MagicMock()
        mock_response.status_code = 200
        mock_response.json.return_value = {"valid": True, "user_id": "user123"}

        with patch("hemory_vault.shared.session_validator.httpx.AsyncClient") as MockClient:
            mock_client = AsyncMock()
            mock_client.post.return_value = mock_response
            mock_client.__aenter__ = AsyncMock(return_value=mock_client)
            mock_client.__aexit__ = AsyncMock(return_value=False)
            MockClient.return_value = mock_client

            result = await validate_session("valid-sid", config_enabled)
            assert result.status == SessionStatus.VALID

    @pytest.mark.asyncio
    async def test_revoked_session(self, config_enabled):
        mock_response = MagicMock()
        mock_response.status_code = 200
        mock_response.json.return_value = {"valid": False, "user_id": None}

        with patch("hemory_vault.shared.session_validator.httpx.AsyncClient") as MockClient:
            mock_client = AsyncMock()
            mock_client.post.return_value = mock_response
            mock_client.__aenter__ = AsyncMock(return_value=mock_client)
            mock_client.__aexit__ = AsyncMock(return_value=False)
            MockClient.return_value = mock_client

            result = await validate_session("revoked-sid", config_enabled)
            assert result.status == SessionStatus.REVOKED
            assert "revoked" in result.message.lower()

    @pytest.mark.asyncio
    async def test_router_returns_500(self, config_enabled):
        mock_response = MagicMock()
        mock_response.status_code = 500

        with patch("hemory_vault.shared.session_validator.httpx.AsyncClient") as MockClient:
            mock_client = AsyncMock()
            mock_client.post.return_value = mock_response
            mock_client.__aenter__ = AsyncMock(return_value=mock_client)
            mock_client.__aexit__ = AsyncMock(return_value=False)
            MockClient.return_value = mock_client

            result = await validate_session("some-sid", config_enabled)
            assert result.status == SessionStatus.UNAVAILABLE
            assert "500" in result.message

    @pytest.mark.asyncio
    async def test_timeout_returns_unavailable(self, config_enabled):
        with patch("hemory_vault.shared.session_validator.httpx.AsyncClient") as MockClient:
            mock_client = AsyncMock()
            mock_client.post.side_effect = httpx.TimeoutException("timed out")
            mock_client.__aenter__ = AsyncMock(return_value=mock_client)
            mock_client.__aexit__ = AsyncMock(return_value=False)
            MockClient.return_value = mock_client

            result = await validate_session("some-sid", config_enabled)
            assert result.status == SessionStatus.UNAVAILABLE
            assert "timed out" in result.message.lower()

    @pytest.mark.asyncio
    async def test_network_error_returns_unavailable(self, config_enabled):
        with patch("hemory_vault.shared.session_validator.httpx.AsyncClient") as MockClient:
            mock_client = AsyncMock()
            mock_client.post.side_effect = httpx.ConnectError("connection refused")
            mock_client.__aenter__ = AsyncMock(return_value=mock_client)
            mock_client.__aexit__ = AsyncMock(return_value=False)
            MockClient.return_value = mock_client

            result = await validate_session("some-sid", config_enabled)
            assert result.status == SessionStatus.UNAVAILABLE
            assert "connection refused" in result.message.lower()

    @pytest.mark.asyncio
    async def test_router_returns_401_is_unavailable(self, config_enabled):
        """401 from Router means wrong/missing service token — config error, retryable."""
        mock_response = MagicMock()
        mock_response.status_code = 401

        with patch("hemory_vault.shared.session_validator.httpx.AsyncClient") as MockClient:
            mock_client = AsyncMock()
            mock_client.post.return_value = mock_response
            mock_client.__aenter__ = AsyncMock(return_value=mock_client)
            mock_client.__aexit__ = AsyncMock(return_value=False)
            MockClient.return_value = mock_client

            result = await validate_session("some-sid", config_enabled)
            assert result.status == SessionStatus.UNAVAILABLE
            assert "401" in result.message

    @pytest.mark.asyncio
    async def test_router_returns_403_is_unavailable(self, config_enabled):
        """403 from Router means invalid service token — config error, retryable."""
        mock_response = MagicMock()
        mock_response.status_code = 403

        with patch("hemory_vault.shared.session_validator.httpx.AsyncClient") as MockClient:
            mock_client = AsyncMock()
            mock_client.post.return_value = mock_response
            mock_client.__aenter__ = AsyncMock(return_value=mock_client)
            mock_client.__aexit__ = AsyncMock(return_value=False)
            MockClient.return_value = mock_client

            result = await validate_session("some-sid", config_enabled)
            assert result.status == SessionStatus.UNAVAILABLE
            assert "403" in result.message
