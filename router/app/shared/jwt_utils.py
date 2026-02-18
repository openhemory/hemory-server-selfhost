"""
JWT 工具函数：签发和验证 JWT access token (RS256)
"""
import jwt
import uuid
import time
from typing import Dict, Any
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.backends import default_backend

from app.shared.config import get_config
from app.shared.logger import setup_logger

logger = setup_logger("jwt_utils")


def generate_access_token(user_id: str, session_id: str) -> str:
    """
    生成 JWT access token (RS256)
    
    Args:
        user_id: 内部用户 ID
        session_id: 当前登录 session 的 UUID (必填)
        
    Returns:
        JWT access token (string)
    """
    config = get_config()
    
    if not config.jwt_private_key:
        raise ValueError("JWT_PRIVATE_KEY not configured")
    
    if not session_id:
        raise ValueError("session_id is required")
    
    now = int(time.time())
    payload = {
        "sub": user_id,
        "iss": "hemory-router",
        "aud": "hemory",
        "iat": now,
        "exp": now + config.access_token_ttl,
        "jti": str(uuid.uuid4()),
        "sid": session_id,
        "vault_url": config.default_vault_url,
    }
    
    # 加载 RSA 私钥
    private_key = serialization.load_pem_private_key(
        config.jwt_private_key.encode(),
        password=None,
        backend=default_backend()
    )
    
    # 签发 JWT（包含 kid 头，与 JWKS 一致）
    token = jwt.encode(
        payload,
        private_key,
        algorithm="RS256",
        headers={"kid": "hemory-2024-01"}
    )
    
    logger.debug(f"Generated access token for user: {user_id[:10]}...")
    return token


def verify_access_token(token: str) -> Dict[str, Any]:
    """
    验证 JWT access token (RS256)
    
    Args:
        token: JWT access token
        
    Returns:
        解码后的 payload (dict)
        
    Raises:
        jwt.ExpiredSignatureError: token 已过期
        jwt.InvalidTokenError: token 无效
    """
    config = get_config()
    
    if not config.jwt_public_key:
        raise ValueError("JWT_PUBLIC_KEY not configured")
    
    # 加载 RSA 公钥
    public_key = serialization.load_pem_public_key(
        config.jwt_public_key.encode(),
        backend=default_backend()
    )
    
    # 验证 JWT
    payload = jwt.decode(
        token,
        public_key,
        algorithms=["RS256"],
        audience="hemory",
        issuer="hemory-router"
    )
    
    logger.debug(f"Verified access token for user: {payload.get('sub', '')[:10]}...")
    return payload


def get_jwks() -> Dict[str, Any]:
    """
    生成 JWKS (JSON Web Key Set) 格式的公钥
    
    Returns:
        JWKS 格式的公钥 (dict)
    """
    config = get_config()
    
    if not config.jwt_public_key:
        raise ValueError("JWT_PUBLIC_KEY not configured")
    
    # 加载 RSA 公钥
    public_key = serialization.load_pem_public_key(
        config.jwt_public_key.encode(),
        backend=default_backend()
    )
    
    # 提取公钥参数
    public_numbers = public_key.public_numbers()
    
    # 转换为 base64url 编码
    import base64
    
    def int_to_base64url(n: int) -> str:
        """将整数转换为 base64url 编码"""
        byte_length = (n.bit_length() + 7) // 8
        n_bytes = n.to_bytes(byte_length, byteorder='big')
        return base64.urlsafe_b64encode(n_bytes).decode().rstrip('=')
    
    n = int_to_base64url(public_numbers.n)
    e = int_to_base64url(public_numbers.e)
    
    jwks = {
        "keys": [
            {
                "kty": "RSA",
                "kid": "hemory-2024-01",
                "use": "sig",
                "alg": "RS256",
                "n": n,
                "e": e
            }
        ]
    }
    
    return jwks
