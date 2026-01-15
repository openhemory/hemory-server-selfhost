"""
Authentication Middleware
"""
from fastapi import HTTPException, Header, status
from typing import Optional

from app.services.redis_service import RedisService
from app.utils.logger import setup_logger

logger = setup_logger("auth.middleware")
redis_service = RedisService()


async def verify_token(authorization: Optional[str] = Header(None)) -> str:
    """
    验证 Bearer Token 并返回 user_id
    """
    if not authorization:
        logger.warning("Missing Authorization header")
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Missing Authorization header"
        )
    
    if not authorization.startswith("Bearer "):
        logger.warning("Invalid Authorization format")
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid Authorization format"
        )
    
    token = authorization[7:]  # Remove "Bearer " prefix
    
    # 从 Redis 获取 user_id（同时延长 TTL）
    user_id = redis_service.get_user_id_by_token(token, extend_ttl=True)
    
    if not user_id:
        logger.warning("Invalid or expired token")
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid or expired token"
        )
    
    logger.debug(f"Token verified for user: {user_id[:10]}...")
    return user_id
