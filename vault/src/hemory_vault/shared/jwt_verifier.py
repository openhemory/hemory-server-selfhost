"""
JWT Verifier for Vault - 从 router JWKS 端点获取公钥并验证 JWT
"""

from __future__ import annotations

import json
import logging
import time
from typing import Any, Optional

import httpx
import jwt

logger = logging.getLogger(__name__)


class JWKSFetchError(Exception):
    """Raised when the JWKS endpoint is unreachable or returns invalid data."""


class KeyNotFoundError(Exception):
    """Raised when the requested kid is not present in the JWKS key set."""


class JWTVerifier:
    """JWT 验证器 - 从 router 获取公钥并缓存"""

    def __init__(self, router_jwks_url: str) -> None:
        self.router_jwks_url = router_jwks_url
        self._public_keys: dict[str, Any] = {}  # kid -> public_key
        self._last_refresh: float = 0
        self._refresh_interval: int = 3600  # 1 小时

    # ------------------------------------------------------------------
    # JWKS fetching
    # ------------------------------------------------------------------

    def _fetch_jwks(self) -> dict[str, Any]:
        """从 router 获取 JWKS。

        Raises:
            JWKSFetchError: 网络或解析失败。
        """
        try:
            response = httpx.get(self.router_jwks_url, timeout=10.0)
            response.raise_for_status()
            return response.json()
        except Exception as e:
            raise JWKSFetchError(f"Failed to fetch JWKS from router: {e}") from e

    # ------------------------------------------------------------------
    # Key extraction / caching
    # ------------------------------------------------------------------

    def _cache_all_keys(self, jwks: dict[str, Any]) -> None:
        """Cache all keys from JWKS keyed by kid."""
        from jwt.algorithms import RSAAlgorithm

        self._public_keys.clear()
        for key_data in jwks.get("keys", []):
            key_kid = key_data.get("kid", "_default")
            self._public_keys[key_kid] = RSAAlgorithm.from_jwk(json.dumps(key_data))

    def get_public_key(
        self,
        force_refresh: bool = False,
        kid: Optional[str] = None,
    ) -> Any:
        """获取 RSA 公钥（带缓存）。

        Raises:
            JWKSFetchError: JWKS 端点不可达。
            KeyNotFoundError: 指定 kid 在 JWKS 中不存在。
        """
        now = time.time()

        # 缓存命中
        if kid and kid in self._public_keys and not force_refresh:
            return self._public_keys[kid]

        # 需要刷新
        if (
            force_refresh
            or not self._public_keys
            or (now - self._last_refresh) > self._refresh_interval
        ):
            jwks = self._fetch_jwks()  # raises JWKSFetchError
            self._cache_all_keys(jwks)
            self._last_refresh = now

        # 按 kid 查找
        if kid:
            if kid in self._public_keys:
                return self._public_keys[kid]
            raise KeyNotFoundError(f"Key with kid '{kid}' not found in JWKS")

        # 无 kid 时返回第一个缓存的 key（向后兼容）
        if self._public_keys:
            return next(iter(self._public_keys.values()))
        raise KeyNotFoundError("No public keys available in JWKS")

    # ------------------------------------------------------------------
    # Token verification
    # ------------------------------------------------------------------

    def verify_token(self, token: str) -> dict[str, Any]:
        """验证 JWT access token。

        Raises:
            jwt.ExpiredSignatureError: token 已过期。
            jwt.InvalidTokenError: token 无效。
            JWKSFetchError: JWKS 端点不可达。
            KeyNotFoundError: kid 在 JWKS 中不存在。
        """
        # Extract kid from JWT header for key selection
        try:
            unverified_header = jwt.get_unverified_header(token)
            kid: Optional[str] = unverified_header.get("kid")
        except jwt.DecodeError:
            kid = None

        try:
            public_key = self.get_public_key(kid=kid)
            return jwt.decode(
                token,
                public_key,
                algorithms=["RS256"],
                audience="hemory",
                issuer="hemory-router",
            )
        except jwt.InvalidTokenError:
            # 可能是公钥轮换，尝试刷新公钥后重试一次
            public_key = self.get_public_key(force_refresh=True, kid=kid)
            return jwt.decode(
                token,
                public_key,
                algorithms=["RS256"],
                audience="hemory",
                issuer="hemory-router",
            )


# ------------------------------------------------------------------
# 全局单例
# ------------------------------------------------------------------

_verifier: Optional[JWTVerifier] = None


def init_jwt_verifier(router_jwks_url: str) -> None:
    """初始化 JWT 验证器。"""
    global _verifier  # noqa: PLW0603
    _verifier = JWTVerifier(router_jwks_url)


def get_jwt_verifier() -> JWTVerifier:
    """获取 JWT 验证器单例。"""
    if _verifier is None:
        msg = "JWT verifier not initialized. Call init_jwt_verifier() first."
        raise RuntimeError(msg)
    return _verifier
