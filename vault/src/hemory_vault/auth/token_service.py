"""JWT 签发 + refresh token 管理。"""

import fcntl
import hashlib
import json
import logging
import secrets
import time
from collections.abc import Callable
from pathlib import Path

import jwt
from cryptography.hazmat.primitives.asymmetric.rsa import RSAPrivateKey

logger = logging.getLogger(__name__)

_REFRESH_FILE = ".refresh_tokens.json"
_ACCESS_TTL = 900  # 15 min
_REFRESH_TTL = 90 * 86400  # 90 days


class TokenService:
    """JWT 签发与 refresh token rotation。"""

    def __init__(self, private_key: RSAPrivateKey, kid: str, data_path: Path) -> None:
        self._private_key = private_key
        self._kid = kid
        self._data_path = data_path
        self._token_file = data_path / _REFRESH_FILE
        self._lock_file = data_path / (_REFRESH_FILE + ".lock")

    # ------------------------------------------------------------------
    # Public API
    # ------------------------------------------------------------------

    def issue_tokens(self, user_id: str) -> dict:
        """签发 access_token + refresh_token。"""
        now = time.time()

        access_token = self._sign_jwt(user_id, now)
        refresh_token = f"hvt_{secrets.token_urlsafe(48)}"  # ~64 字符
        token_hash = self._hash(refresh_token)

        self._with_lock(lambda tokens: self._store_refresh(
            tokens, token_hash, user_id, now,
        ))

        return {
            "access_token": access_token,
            "refresh_token": refresh_token,
            "token_type": "bearer",
            "expires_in": _ACCESS_TTL,
            "user_id": user_id,
        }

    def refresh_tokens(self, refresh_token: str) -> dict | None:
        """Rotation: 消费旧 refresh token，签发新 token 对。"""
        token_hash = self._hash(refresh_token)
        result: dict | None = None

        def _rotate(tokens: dict) -> dict:
            nonlocal result
            tokens = self._cleanup_expired(tokens)
            record = tokens.pop(token_hash, None)
            if record is None:
                return tokens  # 无效或已消费
            # 签发新 token 对
            now = time.time()
            new_refresh = f"hvt_{secrets.token_urlsafe(48)}"
            new_hash = self._hash(new_refresh)
            tokens[new_hash] = {
                "user_id": record["user_id"],
                "created_at": now,
                "expires_at": now + _REFRESH_TTL,
            }
            result = {
                "access_token": self._sign_jwt(record["user_id"], now),
                "refresh_token": new_refresh,
                "token_type": "bearer",
                "expires_in": _ACCESS_TTL,
                "user_id": record["user_id"],
            }
            return tokens

        self._with_lock(_rotate)
        return result

    # ------------------------------------------------------------------
    # JWT 签发
    # ------------------------------------------------------------------

    def _sign_jwt(self, user_id: str, now: float) -> str:
        payload = {
            "sub": user_id,
            "iss": "hemory-vault",
            "aud": "hemory",
            "exp": int(now) + _ACCESS_TTL,
            "iat": int(now),
        }
        return jwt.encode(
            payload,
            self._private_key,
            algorithm="RS256",
            headers={"kid": self._kid},
        )

    # ------------------------------------------------------------------
    # Refresh token 存储（fcntl 文件锁）
    # ------------------------------------------------------------------

    def _with_lock(self, fn: Callable[[dict], dict]) -> None:
        """在文件锁内执行 fn(tokens) -> tokens 并写回。"""
        self._data_path.mkdir(parents=True, exist_ok=True)
        self._lock_file.touch(exist_ok=True)

        with open(self._lock_file, "r") as lf:
            fcntl.flock(lf, fcntl.LOCK_EX)
            try:
                tokens = self._load_tokens()
                tokens = fn(tokens)
                self._save_tokens(tokens)
            finally:
                fcntl.flock(lf, fcntl.LOCK_UN)

    def _load_tokens(self) -> dict:
        if not self._token_file.exists():
            return {}
        try:
            data = json.loads(self._token_file.read_text())
            if isinstance(data, dict):
                return data
        except (json.JSONDecodeError, OSError):
            logger.warning("Refresh token 文件损坏，重置")
        return {}

    def _save_tokens(self, tokens: dict) -> None:
        self._token_file.write_text(json.dumps(tokens))

    @staticmethod
    def _cleanup_expired(tokens: dict) -> dict:
        now = time.time()
        return {k: v for k, v in tokens.items() if now <= v.get("expires_at", 0)}

    @staticmethod
    def _store_refresh(tokens: dict, token_hash: str, user_id: str, now: float) -> dict:
        tokens = TokenService._cleanup_expired(tokens)
        tokens[token_hash] = {
            "user_id": user_id,
            "created_at": now,
            "expires_at": now + _REFRESH_TTL,
        }
        return tokens

    @staticmethod
    def _hash(token: str) -> str:
        return hashlib.sha256(token.encode()).hexdigest()
