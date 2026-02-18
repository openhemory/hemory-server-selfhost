"""Vault endpoint registration — register with Router and heartbeat.

VaultRegistrar runs as a background asyncio Task inside the FastAPI lifespan.
It periodically POSTs the vault's endpoint list to Router, keeping the
registration alive via TTL refresh (heartbeat = full re-register).

Usage:
    registrar = VaultRegistrar(config, vault_id, endpoints)
    await registrar.start()   # spawns background task
    ...
    await registrar.stop()    # graceful shutdown
    await registrar.register()  # manual re-register
"""

from __future__ import annotations

import asyncio
import logging
import socket
from typing import Sequence

import httpx

from hemory_vault import __version__
from hemory_vault.config import EndpointConfig, EndpointType, VaultConfig

logger = logging.getLogger(__name__)

# Timing constants
HEARTBEAT_INTERVAL = 120  # 2 minutes
RETRY_BASE_INTERVAL = 30  # 30 seconds
RETRY_MAX_INTERVAL = 300  # 5 minutes
CONNECT_TIMEOUT = 5.0
READ_TIMEOUT = 10.0
STOP_TIMEOUT = 5.0

# Emoji mapping for endpoint types
_TYPE_EMOJI = {
    EndpointType.TUNNEL: "🌐",
    EndpointType.LAN: "🏠",
    EndpointType.LOOPBACK: "💻",
}


def detect_lan_ip() -> str | None:
    """Detect the primary LAN IP address of this machine."""
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("8.8.8.8", 80))
            return s.getsockname()[0]
    except Exception:
        return None


def collect_endpoints(config: VaultConfig, vault_id: str) -> list[EndpointConfig]:
    """Build the full endpoint list from config + auto-detected listen address.
    
    Always includes the Router tunnel endpoint as the first (primary) endpoint.
    Adds LAN endpoints based on listen address (excludes loopback).
    """
    endpoints: list[EndpointConfig] = []
    
    # 1. Add Router tunnel endpoint (primary, always first)
    tunnel_url = f"{config.router_public_url.rstrip('/')}/vault/{vault_id}"
    tunnel = EndpointConfig(url=tunnel_url, type=EndpointType.TUNNEL)
    endpoints.append(tunnel)
    logger.info("Added tunnel endpoint: %s", tunnel_url)
    
    # 2. Add custom endpoints from config
    for ep in config.registration_endpoints:
        if not any(e.url == ep.url for e in endpoints):
            endpoints.append(ep)
            logger.info("Added custom endpoint: %s (type=%s)", ep.url, ep.type.value)

    # 3. Auto-detect LAN endpoint from listen address
    host = config.host
    port = config.port

    # Skip loopback addresses entirely
    if host in ("127.0.0.1", "localhost"):
        logger.debug("Skipping loopback address %s (not useful for remote clients)", host)
        return endpoints
    
    if host == "0.0.0.0":
        # Detect LAN IP only (skip loopback)
        lan_ip = detect_lan_ip()
        if lan_ip:
            lan = EndpointConfig(url=f"http://{lan_ip}:{port}", type=EndpointType.LAN)
            if not any(e.url == lan.url for e in endpoints):
                endpoints.append(lan)
                logger.info("Auto-detected LAN endpoint: %s", lan.url)
    else:
        # Specific IP binding
        auto = EndpointConfig(url=f"http://{host}:{port}", type=EndpointType.LAN)
        if not any(e.url == auto.url for e in endpoints):
            endpoints.append(auto)
            logger.info("Auto-detected LAN endpoint: %s", auto.url)

    return endpoints


class VaultRegistrar:
    """Manages vault endpoint registration with Router."""

    def __init__(
        self,
        config: VaultConfig,
        vault_id: str,
        endpoints: Sequence[EndpointConfig],
    ) -> None:
        self._config = config
        self._vault_id = vault_id
        self._endpoints = list(endpoints)
        self._task: asyncio.Task | None = None
        self._running = False
        self._registered = False
        self._last_error: str | None = None

    @property
    def vault_id(self) -> str:
        return self._vault_id

    @property
    def endpoints(self) -> list[EndpointConfig]:
        return list(self._endpoints)

    @property
    def is_registered(self) -> bool:
        return self._registered

    async def register(self) -> bool:
        """Send registration request to Router. Returns True on success."""
        url = f"{self._config.router_url.rstrip('/')}/api/v1/vault/register"
        headers: dict[str, str] = {}
        if self._config.router_service_token:
            headers["X-Service-Token"] = self._config.router_service_token

        payload = {
            "vaultId": self._vault_id,
            "endpoints": [
                {"url": ep.url, "type": ep.type.value}
                for ep in self._endpoints
            ],
        }

        ep_summary = ", ".join(f"{ep.type.value}={ep.url}" for ep in self._endpoints)
        logger.info(
            "Registering vault with Router: url=%s, vault_id=%s, endpoints=[%s]",
            url, self._vault_id, ep_summary,
        )
        logger.debug("Registration payload: %s", payload)

        try:
            async with httpx.AsyncClient(
                timeout=httpx.Timeout(
                    connect=CONNECT_TIMEOUT,
                    read=READ_TIMEOUT,
                    write=READ_TIMEOUT,
                    pool=CONNECT_TIMEOUT,
                )
            ) as client:
                resp = await client.post(url, json=payload, headers=headers)

            if resp.status_code in (200, 201):
                self._registered = True
                self._last_error = None
                logger.info(
                    "Vault registered successfully: vault_id=%s, router=%s, "
                    "status=%d, endpoints=[%s]",
                    self._vault_id, self._config.router_url,
                    resp.status_code, ep_summary,
                )
                return True

            body = resp.text[:200] if resp.text else "(empty)"
            if resp.status_code in (401, 403):
                self._last_error = f"Authentication failed (HTTP {resp.status_code})"
                logger.error(
                    "Registration failed: authentication error (HTTP %d), "
                    "router=%s, response=%s. Check HEMORY_VAULT_ROUTER_SERVICE_TOKEN",
                    resp.status_code, url, body,
                )
            else:
                self._last_error = f"HTTP {resp.status_code}"
                logger.error(
                    "Registration failed: HTTP %d, router=%s, response=%s",
                    resp.status_code, url, body,
                )

        except httpx.TimeoutException:
            self._last_error = "Request timed out"
            logger.error("Registration failed: request timed out (connect=%ss, read=%ss), router=%s",
                         CONNECT_TIMEOUT, READ_TIMEOUT, url)
        except httpx.ConnectError as exc:
            self._last_error = "Router unreachable"
            logger.error("Registration failed: Router unreachable at %s, error=%s", url, exc)
        except Exception as exc:
            self._last_error = str(exc)
            logger.error("Registration failed: %s, router=%s", exc, url)

        self._registered = False
        return False

    async def start(self) -> None:
        """Start the background heartbeat loop."""
        if self._task is not None:
            return
        self._running = True
        self._task = asyncio.create_task(self._heartbeat_loop(), name="vault-registrar")
        logger.debug("VaultRegistrar background task started")

    async def stop(self) -> None:
        """Stop the background heartbeat loop gracefully."""
        self._running = False
        if self._task is not None:
            self._task.cancel()
            try:
                await asyncio.wait_for(self._task, timeout=STOP_TIMEOUT)
            except (asyncio.CancelledError, asyncio.TimeoutError):
                pass
            self._task = None
        logger.debug("VaultRegistrar stopped")

    async def _heartbeat_loop(self) -> None:
        """Registration + heartbeat loop with exponential backoff on failure."""
        retry_interval = RETRY_BASE_INTERVAL
        ep_summary = ", ".join(f"{ep.type.value}={ep.url}" for ep in self._endpoints)
        logger.info(
            "Heartbeat loop started: vault_id=%s, router=%s, "
            "heartbeat=%ds, retry_base=%ds, endpoints=[%s]",
            self._vault_id, self._config.router_url,
            HEARTBEAT_INTERVAL, RETRY_BASE_INTERVAL, ep_summary,
        )

        while self._running:
            try:
                success = await self.register()
                self._log_registration_banner(success)

                if success:
                    retry_interval = RETRY_BASE_INTERVAL  # reset backoff
                    logger.debug(
                        "Next heartbeat in %ds: vault_id=%s",
                        HEARTBEAT_INTERVAL, self._vault_id,
                    )
                    await asyncio.sleep(HEARTBEAT_INTERVAL)
                else:
                    logger.warning(
                        "Registration failed, retrying in %ds (backoff): vault_id=%s",
                        retry_interval, self._vault_id,
                    )
                    await asyncio.sleep(retry_interval)
                    retry_interval = min(retry_interval * 2, RETRY_MAX_INTERVAL)

            except asyncio.CancelledError:
                logger.info("Heartbeat loop cancelled: vault_id=%s", self._vault_id)
                break
            except Exception as exc:
                logger.error(
                    "Heartbeat loop error: %s, retrying in %ds, vault_id=%s",
                    exc, retry_interval, self._vault_id,
                )
                await asyncio.sleep(retry_interval)
                retry_interval = min(retry_interval * 2, RETRY_MAX_INTERVAL)

    def _log_registration_banner(self, success: bool) -> None:
        """Log a prominent banner showing registration status."""
        # Only log the full banner on first registration or status change
        if success and self._registered and not hasattr(self, "_banner_shown"):
            self._banner_shown = True
        elif success and hasattr(self, "_banner_shown"):
            # Heartbeat success — debug only
            logger.debug("Heartbeat sent")
            return
        elif not success and hasattr(self, "_banner_shown"):
            # Was registered, now failed
            del self._banner_shown

        lines: list[str] = []
        w = 58  # inner width

        lines.append("╔" + "═" * w + "╗")
        lines.append("║" + f"  Hemory Vault v{__version__} — Endpoint Registration".ljust(w) + "║")
        lines.append("╠" + "═" * w + "╣")
        lines.append("║" + f"  Vault ID:  {self._vault_id}".ljust(w) + "║")
        lines.append("║" + f"  Router:    {self._config.router_url}".ljust(w) + "║")
        lines.append("║" + " " * w + "║")
        lines.append("║" + "  Endpoints:".ljust(w) + "║")

        for ep in self._endpoints:
            emoji = _TYPE_EMOJI.get(ep.type, "❓")
            line = f"    {emoji} {ep.type.value:<9} {ep.url}"
            lines.append("║" + line.ljust(w) + "║")

        lines.append("║" + " " * w + "║")

        if success:
            status_line = "  Status: ✅ Registered"
        else:
            reason = self._last_error or "Unknown error"
            status_line = f"  Status: ❌ Registration Failed: {reason}"

        lines.append("║" + status_line.ljust(w) + "║")
        lines.append("╚" + "═" * w + "╝")

        banner = "\n".join(lines)
        if success:
            logger.info("\n%s", banner)
        else:
            logger.warning("\n%s", banner)
