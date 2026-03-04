"""PiBridgeProcess — manage pi-bridge Node.js subprocess lifecycle."""

from __future__ import annotations

import asyncio
import logging
import os
import signal
from pathlib import Path

from hemory_vault.llm.client import PiBridgeClient

logger = logging.getLogger(__name__)

_MAX_RESTARTS = 3
_RESTART_DELAY_S = 2
_HEALTH_TIMEOUT_S = 10
_SHUTDOWN_TIMEOUT_S = 10


class PiBridgeProcess:
    """Manages pi-bridge as a child process for local development."""

    def __init__(
        self,
        pi_bridge_url: str,
        server_path: Path | None = None,
        config_dir: Path | None = None,
    ) -> None:
        self._url = pi_bridge_url
        self._server_path = server_path or self._find_server_path()
        self._config_dir = config_dir
        self._proc: asyncio.subprocess.Process | None = None
        self._restart_count = 0
        self._managed = False  # True if we started the process
        self._monitor_task: asyncio.Task | None = None

    async def ensure_running(self) -> None:
        """Check if pi-bridge is reachable; start as subprocess if not."""
        client = PiBridgeClient(self._url)
        try:
            if await client.health_check():
                logger.info("pi-bridge already running at %s", self._url)
                return
        finally:
            await client.close()

        await self._start()
        self._managed = True
        self._monitor_task = asyncio.create_task(self._monitor())

    async def stop(self) -> None:
        """Stop the managed pi-bridge process."""
        if self._monitor_task:
            self._monitor_task.cancel()
            try:
                await self._monitor_task
            except asyncio.CancelledError:
                pass
            self._monitor_task = None

        if self._proc and self._proc.returncode is None:
            logger.info("Stopping pi-bridge subprocess (pid=%s)", self._proc.pid)
            try:
                self._proc.send_signal(signal.SIGTERM)
                try:
                    await asyncio.wait_for(self._proc.wait(), timeout=_SHUTDOWN_TIMEOUT_S)
                except asyncio.TimeoutError:
                    logger.warning("pi-bridge did not stop in %ds, sending SIGKILL", _SHUTDOWN_TIMEOUT_S)
                    self._proc.kill()
                    await self._proc.wait()
            except ProcessLookupError:
                pass
            self._proc = None

    async def _start(self) -> None:
        """Start pi-bridge as a subprocess."""
        env = {**os.environ}
        
        # Load .env file from vault working directory if exists
        vault_root = Path.cwd()
        env_file = vault_root / ".env"
        if env_file.exists():
            logger.info("Loading environment from %s", env_file)
            with open(env_file) as f:
                for line in f:
                    line = line.strip()
                    if line and not line.startswith("#") and "=" in line:
                        key, value = line.split("=", 1)
                        env[key.strip()] = value.strip()
        
        if self._config_dir:
            env["PI_BRIDGE_CONFIG_DIR"] = str(self._config_dir)

        # Extract port from URL
        from urllib.parse import urlparse
        parsed = urlparse(self._url)
        if parsed.port:
            env["PI_BRIDGE_PORT"] = str(parsed.port)

        # Log file path in vault data directory
        log_path = self._config_dir.parent / "pi-bridge.log" if self._config_dir else Path.cwd() / "pi-bridge.log"
        log_file = open(log_path, "a", buffering=1)  # Line-buffered

        logger.info("Starting pi-bridge: node %s (log: %s)", self._server_path, log_path)
        self._proc = await asyncio.create_subprocess_exec(
            "node", str(self._server_path),
            env=env,
            stdout=log_file,
            stderr=asyncio.subprocess.STDOUT,  # Merge stderr to stdout
        )

        # Wait for health check to pass
        client = PiBridgeClient(self._url)
        try:
            for _ in range(int(_HEALTH_TIMEOUT_S / 0.5)):
                if await client.health_check():
                    logger.info("pi-bridge started (pid=%s)", self._proc.pid)
                    return
                if self._proc.returncode is not None:
                    raise RuntimeError(f"pi-bridge exited immediately (code={self._proc.returncode})")
                await asyncio.sleep(0.5)
        except Exception:
            await self._kill_proc()
            raise
        finally:
            await client.close()

        # Health check timed out — kill the lingering process before raising.
        await self._kill_proc()
        raise RuntimeError(f"pi-bridge failed to become healthy within {_HEALTH_TIMEOUT_S}s")

    async def _kill_proc(self) -> None:
        """Forcefully terminate the subprocess."""
        if self._proc and self._proc.returncode is None:
            logger.warning("Killing pi-bridge subprocess (pid=%s)", self._proc.pid)
            try:
                self._proc.kill()
                await self._proc.wait()
            except ProcessLookupError:
                pass
        self._proc = None

    async def _monitor(self) -> None:
        """Monitor subprocess and restart on crash."""
        while self._managed and self._proc:
            try:
                await self._proc.wait()
            except asyncio.CancelledError:
                return

            if not self._managed:
                return

            if self._restart_count >= _MAX_RESTARTS:
                logger.error("pi-bridge crashed %d times, giving up", _MAX_RESTARTS)
                return

            self._restart_count += 1
            logger.warning(
                "pi-bridge crashed (exit=%s), restarting (%d/%d)...",
                self._proc.returncode, self._restart_count, _MAX_RESTARTS,
            )
            await asyncio.sleep(_RESTART_DELAY_S)
            try:
                await self._start()
            except Exception as exc:
                logger.error("Failed to restart pi-bridge: %s", exc)
                return

    def _find_server_path(self) -> Path:
        """Find server.mjs relative to the vault package."""
        # Try relative to this file: vault/src/hemory_vault/llm/ → ../../../../pi-bridge/
        candidates = [
            Path(__file__).resolve().parents[4] / "pi-bridge" / "server.mjs",
            Path.cwd() / "pi-bridge" / "server.mjs",
        ]
        for p in candidates:
            if p.exists():
                return p
        return candidates[0]  # Return first candidate even if not found
