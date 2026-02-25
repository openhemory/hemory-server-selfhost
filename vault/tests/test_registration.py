"""Tests for VaultRegistrar — registration, heartbeat, banner, and lifecycle."""

from __future__ import annotations

import asyncio
import logging
from unittest.mock import AsyncMock, patch

import httpx
import pytest

from hemory_vault.config import EndpointConfig, EndpointType, VaultConfig
from hemory_vault.shared.registration import (
    VaultRegistrar,
    collect_endpoints,
)

VAULT_ID = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"


@pytest.fixture
def config(tmp_path):
    return VaultConfig(
        vault_data_path=tmp_path,
        host="0.0.0.0",
        port=8300,
        router_url="http://127.0.0.1:8033",
        router_public_url="https://hemory.net",
        router_service_token="test-token",
        registration_enabled=True,
        registration_endpoints=[
            EndpointConfig(url="https://vault.example.com:8443", type=EndpointType.TUNNEL),
        ],
    )


@pytest.fixture
def registrar(config):
    endpoints = collect_endpoints(config, VAULT_ID)
    return VaultRegistrar(config, VAULT_ID, endpoints)


# --- collect_endpoints ---

def test_collect_endpoints_loopback(tmp_path):
    """Loopback host should only produce tunnel endpoint (LAN skipped)."""
    cfg = VaultConfig(vault_data_path=tmp_path, host="127.0.0.1", port=8300,
                      router_public_url="https://hemory.net")
    eps = collect_endpoints(cfg, VAULT_ID)
    # Only tunnel endpoint — loopback is excluded
    assert len(eps) == 1
    assert eps[0].type == EndpointType.TUNNEL
    assert eps[0].url == f"https://{VAULT_ID[-12:]}.hemory.net"


def test_collect_endpoints_wildcard(tmp_path):
    """Wildcard host should produce tunnel + LAN endpoints."""
    cfg = VaultConfig(vault_data_path=tmp_path, host="0.0.0.0", port=8300,
                      router_public_url="https://hemory.net")
    eps = collect_endpoints(cfg, VAULT_ID)
    types = [e.type for e in eps]
    # Tunnel is always first
    assert eps[0].type == EndpointType.TUNNEL
    assert eps[0].url == f"https://{VAULT_ID[-12:]}.hemory.net"
    # LAN should be auto-detected
    assert EndpointType.LAN in types


def test_collect_endpoints_with_configured(config):
    eps = collect_endpoints(config, VAULT_ID)
    urls = [e.url for e in eps]
    # Tunnel endpoint from router_public_url
    assert f"https://{VAULT_ID[-12:]}.hemory.net" in urls
    # Custom configured endpoint
    assert "https://vault.example.com:8443" in urls


def test_collect_endpoints_no_duplicates(tmp_path):
    """Tunnel endpoint should not be duplicated even if in registration_endpoints."""
    tunnel_url = f"https://{VAULT_ID[-12:]}.hemory.net"
    cfg = VaultConfig(
        vault_data_path=tmp_path,
        host="127.0.0.1",
        port=8300,
        router_public_url="https://hemory.net",
        registration_endpoints=[
            EndpointConfig(url=tunnel_url, type=EndpointType.TUNNEL),
        ],
    )
    eps = collect_endpoints(cfg, VAULT_ID)
    tunnel_eps = [e for e in eps if e.url == tunnel_url]
    assert len(tunnel_eps) == 1


def test_collect_endpoints_lan_host(tmp_path):
    """Specific LAN host should produce tunnel + LAN endpoints."""
    cfg = VaultConfig(vault_data_path=tmp_path, host="192.168.1.50", port=8300,
                      router_public_url="https://hemory.net")
    eps = collect_endpoints(cfg, VAULT_ID)
    assert eps[0].type == EndpointType.TUNNEL
    lan_eps = [e for e in eps if e.type == EndpointType.LAN]
    assert len(lan_eps) == 1
    assert lan_eps[0].url == "http://192.168.1.50:8300"


# --- register() ---

@pytest.mark.asyncio
async def test_register_success(registrar):
    mock_resp = httpx.Response(201, json={"message": "Vault registered"})
    with patch("hemory_vault.shared.registration.httpx.AsyncClient") as mock_cls:
        mock_client = AsyncMock()
        mock_client.post = AsyncMock(return_value=mock_resp)
        mock_client.__aenter__ = AsyncMock(return_value=mock_client)
        mock_client.__aexit__ = AsyncMock(return_value=False)
        mock_cls.return_value = mock_client

        result = await registrar.register()

    assert result is True
    assert registrar.is_registered is True


@pytest.mark.asyncio
async def test_register_auth_failure(registrar):
    mock_resp = httpx.Response(403, json={"error": "INVALID_SERVICE_TOKEN"})
    with patch("hemory_vault.shared.registration.httpx.AsyncClient") as mock_cls:
        mock_client = AsyncMock()
        mock_client.post = AsyncMock(return_value=mock_resp)
        mock_client.__aenter__ = AsyncMock(return_value=mock_client)
        mock_client.__aexit__ = AsyncMock(return_value=False)
        mock_cls.return_value = mock_client

        result = await registrar.register()

    assert result is False
    assert registrar.is_registered is False


@pytest.mark.asyncio
async def test_register_network_error(registrar):
    with patch("hemory_vault.shared.registration.httpx.AsyncClient") as mock_cls:
        mock_client = AsyncMock()
        mock_client.post = AsyncMock(side_effect=httpx.ConnectError("Connection refused"))
        mock_client.__aenter__ = AsyncMock(return_value=mock_client)
        mock_client.__aexit__ = AsyncMock(return_value=False)
        mock_cls.return_value = mock_client

        result = await registrar.register()

    assert result is False
    assert registrar.is_registered is False


@pytest.mark.asyncio
async def test_register_timeout(registrar):
    with patch("hemory_vault.shared.registration.httpx.AsyncClient") as mock_cls:
        mock_client = AsyncMock()
        mock_client.post = AsyncMock(side_effect=httpx.TimeoutException("timed out"))
        mock_client.__aenter__ = AsyncMock(return_value=mock_client)
        mock_client.__aexit__ = AsyncMock(return_value=False)
        mock_cls.return_value = mock_client

        result = await registrar.register()

    assert result is False


# --- start() / stop() ---

@pytest.mark.asyncio
async def test_start_and_stop(registrar):
    with patch.object(registrar, "register", new_callable=AsyncMock, return_value=True):
        await registrar.start()
        assert registrar._task is not None
        # Let the loop run briefly
        await asyncio.sleep(0.1)
        await registrar.stop()
        assert registrar._task is None


@pytest.mark.asyncio
async def test_stop_without_start(registrar):
    """stop() on a never-started registrar should be a no-op."""
    await registrar.stop()
    assert registrar._task is None


# --- banner logging ---

def test_banner_success(registrar, caplog):
    with caplog.at_level(logging.INFO):
        registrar._registered = True
        registrar._last_error = None
        registrar._log_registration_banner(success=True)

    output = caplog.text
    assert "Endpoint Registration" in output
    assert "✅ Registered" in output
    assert VAULT_ID in output
    assert "vault.example.com" in output


def test_banner_failure(registrar, caplog):
    with caplog.at_level(logging.WARNING):
        registrar._registered = False
        registrar._last_error = "Router unreachable"
        registrar._log_registration_banner(success=False)

    output = caplog.text
    assert "❌ Registration Failed" in output
    assert "Router unreachable" in output
