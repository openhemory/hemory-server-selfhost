"""
Apple Identity Token 验证器
- 获取和缓存 Apple JWKS 公钥
- 验证 Apple 签发的 identity token (JWT)
- 支持开发模式 pass-through（跳过签名验证）
"""
import jwt
import httpx
import json
from typing import Dict, Any
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.backends import default_backend

from app.shared.config import get_config
from app.shared.redis import RedisService
from app.shared.logger import setup_logger

logger = setup_logger("apple_verifier")

APPLE_JWKS_URL = "https://appleid.apple.com/auth/keys"
APPLE_JWKS_CACHE_KEY = "auth:apple_jwks"
APPLE_JWKS_TTL = 86400  # 24 小时


class AppleServiceError(Exception):
    """Apple 服务依赖故障（JWKS 获取失败、网络超时等）"""
    pass


class AppleVerifier:
    """Apple Identity Token 验证器"""
    
    def __init__(self):
        self.config = get_config()
        self.redis = RedisService()
    
    async def get_apple_public_keys(self, force_refresh: bool = False) -> Dict[str, Any]:
        """
        获取 Apple JWKS 公钥（带缓存）
        
        Args:
            force_refresh: 强制刷新缓存
            
        Returns:
            JWKS 格式的公钥集合
        """
        # 尝试从 Redis 缓存读取
        if not force_refresh:
            cached = self.redis.client.get(APPLE_JWKS_CACHE_KEY)
            if cached:
                logger.debug("Using cached Apple JWKS")
                return json.loads(cached)
        
        # 从 Apple 获取公钥
        logger.info("Fetching Apple JWKS from Apple servers...")
        try:
            async with httpx.AsyncClient() as client:
                response = await client.get(APPLE_JWKS_URL, timeout=10.0)
                response.raise_for_status()
                jwks = response.json()
            
            # 缓存到 Redis
            self.redis.client.set(
                APPLE_JWKS_CACHE_KEY,
                json.dumps(jwks),
                ex=APPLE_JWKS_TTL
            )
            
            logger.info("Apple JWKS fetched and cached successfully")
            return jwks
            
        except Exception as e:
            logger.error(f"Failed to fetch Apple JWKS: {e}")
            raise AppleServiceError(f"Failed to fetch Apple JWKS: {e}")
    
    def _get_public_key_from_jwks(self, jwks: Dict[str, Any], kid: str) -> Any:
        """
        从 JWKS 中提取指定 kid 的公钥
        
        Args:
            jwks: JWKS 格式的公钥集合
            kid: Key ID
            
        Returns:
            RSA 公钥对象
        """
        for key in jwks.get("keys", []):
            if key.get("kid") == kid:
                # 将 JWK 转换为 PEM 格式
                from jwt.algorithms import RSAAlgorithm
                return RSAAlgorithm.from_jwk(json.dumps(key))
        
        raise ValueError(f"Public key with kid '{kid}' not found in Apple JWKS")
    
    async def verify_identity_token(self, identity_token: str) -> Dict[str, Any]:
        """
        验证 Apple identity token
        
        Args:
            identity_token: Apple 签发的 identity token (JWT)
            
        Returns:
            解码后的 payload，包含 sub (Apple User ID)
            
        Raises:
            ValueError: 验证失败
        """
        # 开发模式：跳过签名验证
        if self.config.apple_pass_through:
            logger.warning("APPLE_PASS_THROUGH enabled - skipping signature verification")
            try:
                # 不验证签名，直接解码
                payload = jwt.decode(
                    identity_token,
                    options={"verify_signature": False}
                )
                logger.info(f"Pass-through mode: decoded token for Apple User ID: {payload.get('sub', '')[:10]}...")
                return payload
            except Exception as e:
                logger.error(f"Failed to decode identity token in pass-through mode: {e}")
                raise ValueError(f"Invalid identity token format: {e}")
        
        # 生产模式：完整验证
        try:
            # 1. 解码 header 获取 kid
            unverified_header = jwt.get_unverified_header(identity_token)
            kid = unverified_header.get("kid")
            
            if not kid:
                raise ValueError("Identity token missing 'kid' in header")
            
            # 2. 获取 Apple 公钥
            jwks = await self.get_apple_public_keys()
            public_key = self._get_public_key_from_jwks(jwks, kid)
            
            # 3. 验证 JWT（支持多个 Bundle ID）
            # 提前读取并缓存，配置错误在此抛 RuntimeError → 外层映射为 500
            try:
                allowed_audiences = self.config.apple_bundle_ids
            except ValueError as e:
                raise RuntimeError(f"Server configuration error: {e}")
            
            payload = jwt.decode(
                identity_token,
                public_key,
                algorithms=["RS256"],
                audience=allowed_audiences,
                issuer="https://appleid.apple.com"
            )
            
            logger.info(f"Identity token verified for Apple User ID: {payload.get('sub', '')[:10]}... (aud: {payload.get('aud')})")
            return payload
            
        except jwt.ExpiredSignatureError:
            logger.warning("Identity token expired")
            raise ValueError("Identity token expired")
        except jwt.InvalidAudienceError:
            # 使用 apple_bundle_id 原始字符串，避免再次调用 apple_bundle_ids 属性
            logger.warning(f"Identity token audience mismatch (allowed: {self.config.apple_bundle_id})")
            raise ValueError("Identity token audience mismatch")
        except jwt.InvalidIssuerError:
            logger.warning("Identity token issuer mismatch")
            raise ValueError("Identity token issuer mismatch")
        except jwt.InvalidTokenError as e:
            # 可能是公钥轮换，尝试刷新公钥后重试一次
            logger.warning(f"Identity token validation failed: {e}, retrying with fresh keys...")
            try:
                jwks = await self.get_apple_public_keys(force_refresh=True)
                public_key = self._get_public_key_from_jwks(jwks, kid)
                
                # allowed_audiences 已在上方缓存，但此处在新 except 块中需重新获取
                try:
                    allowed_audiences = self.config.apple_bundle_ids
                except ValueError as e:
                    raise RuntimeError(f"Server configuration error: {e}")
                
                payload = jwt.decode(
                    identity_token,
                    public_key,
                    algorithms=["RS256"],
                    audience=allowed_audiences,
                    issuer="https://appleid.apple.com"
                )
                
                logger.info("Identity token verified after key refresh")
                return payload
                
            except jwt.InvalidTokenError as retry_error:
                # 重试后仍然是 JWT 错误 → token 确实无效
                logger.error(f"Identity token validation failed after retry: {retry_error}")
                raise ValueError(f"Invalid identity token: {retry_error}")
            except (ValueError, RuntimeError, AppleServiceError):
                # 配置错误、服务故障 → 向上传播，不包装
                raise
        except (ValueError, RuntimeError, AppleServiceError):
            # ValueError = token 验证失败, RuntimeError = 配置错误, AppleServiceError = 服务故障 → 直接向上传播
            raise
        except Exception as e:
            logger.error(f"Unexpected error verifying identity token: {e}")
            raise ValueError(f"Failed to verify identity token: {e}")


# 单例
_verifier: AppleVerifier | None = None


def get_apple_verifier() -> AppleVerifier:
    """获取 Apple 验证器单例"""
    global _verifier
    if _verifier is None:
        _verifier = AppleVerifier()
    return _verifier
