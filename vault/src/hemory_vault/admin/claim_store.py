"""
Claim Token Store — 文件存储 claim token，带 TTL 和数量限制。
支持多 worker / 多实例共享。
"""
import fcntl
import json
import logging
import secrets
import time
from pathlib import Path

from hemory_vault.config import load_config

logger = logging.getLogger(__name__)

MAX_TOKENS = 10


def _store_path() -> Path:
    config = load_config()
    p = config.vault_data_path / "claim_tokens.json"
    p.parent.mkdir(parents=True, exist_ok=True)
    return p


def _read_tokens(path: Path) -> dict[str, dict]:
    if not path.exists():
        return {}
    try:
        data = json.loads(path.read_text())
        if isinstance(data, dict):
            return data
    except (json.JSONDecodeError, OSError):
        logger.warning("Corrupt claim token file, resetting")
    return {}


def _write_tokens(path: Path, tokens: dict[str, dict]) -> None:
    path.write_text(json.dumps(tokens))


def _cleanup_expired(tokens: dict[str, dict]) -> dict[str, dict]:
    now = time.time()
    return {k: v for k, v in tokens.items() if now <= v.get("expires_at", 0)}


class ClaimStore:
    """文件级 claim token 存储，通过 fcntl 文件锁保证多进程安全。"""

    def generate_token(self, ttl: int = 300, vault_name: str = "Hemory Vault") -> dict:
        path = _store_path()
        lock_path = path.with_suffix(".lock")
        lock_path.touch(exist_ok=True)

        with open(lock_path, "r") as lf:
            fcntl.flock(lf, fcntl.LOCK_EX)
            try:
                tokens = _cleanup_expired(_read_tokens(path))

                if len(tokens) >= MAX_TOKENS:
                    oldest_key = min(tokens, key=lambda k: tokens[k]["created_at"])
                    del tokens[oldest_key]
                    logger.info("Evicted oldest claim token (limit=%d)", MAX_TOKENS)

                token = secrets.token_urlsafe(32)
                now = time.time()
                record = {
                    "token": token,
                    "created_at": now,
                    "expires_at": now + ttl,
                    "vault_name": vault_name,
                }
                tokens[token] = record
                _write_tokens(path, tokens)
            finally:
                fcntl.flock(lf, fcntl.LOCK_UN)

        logger.info("Claim token generated (ttl=%ds, active=%d)", ttl, len(tokens))
        return {
            "token": token,
            "expires_at": int(record["expires_at"]),
            "vault_name": vault_name,
            "ttl": ttl,
        }

    def verify_and_consume(self, token: str) -> dict | None:
        path = _store_path()
        lock_path = path.with_suffix(".lock")
        lock_path.touch(exist_ok=True)

        with open(lock_path, "r") as lf:
            fcntl.flock(lf, fcntl.LOCK_EX)
            try:
                tokens = _cleanup_expired(_read_tokens(path))
                record = tokens.pop(token, None)
                _write_tokens(path, tokens)
            finally:
                fcntl.flock(lf, fcntl.LOCK_UN)

        if record is None:
            logger.warning("Claim token not found or expired")
            return None

        if time.time() > record["expires_at"]:
            logger.warning("Claim token expired at verify time")
            return None

        logger.info("Claim token verified and consumed")
        return {"valid": True, "vault_name": record["vault_name"]}

    def active_count(self) -> int:
        path = _store_path()
        tokens = _cleanup_expired(_read_tokens(path))
        return len(tokens)
