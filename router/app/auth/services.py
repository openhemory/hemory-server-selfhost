"""
Auth Domain Services
"""
import time
import hashlib
from typing import Dict, Any

from app.shared.redis import RedisService
from app.shared.logger import setup_logger

logger = setup_logger("auth.services")


def map_apple_user_id_to_internal(apple_user_id: str) -> str:
    """
    将 Apple User ID 映射为内部 user_id
    
    Args:
        apple_user_id: Apple 签发的用户 ID
        
    Returns:
        内部 user_id (SHA-256 前 16 位 hex)
    """
    hash_digest = hashlib.sha256(apple_user_id.encode()).hexdigest()
    user_id = hash_digest[:16]
    return user_id


def get_or_create_user(
    apple_user_id: str,
    email: str | None = None,
    display_name: str | None = None
) -> Dict[str, Any]:
    """
    获取或创建用户记录
    
    Args:
        apple_user_id: Apple User ID
        email: 用户邮箱（可选）
        display_name: 用户显示名（可选）
        
    Returns:
        用户记录 (dict)
    """
    redis = RedisService()
    user_id = map_apple_user_id_to_internal(apple_user_id)
    user_key = f"user:{user_id}"
    
    # 检查用户是否已存在
    existing_user = redis.client.hgetall(user_key)
    
    if existing_user:
        # 更新最后登录时间
        redis.client.hset(user_key, "last_login_at", int(time.time()))
        logger.info(f"Existing user login: {user_id}")
        
        return {
            "user_id": user_id,
            "apple_user_id": existing_user.get("apple_user_id"),
            "email": existing_user.get("email"),
            "display_name": existing_user.get("display_name"),
            "created_at": int(existing_user.get("created_at", 0)),
            "last_login_at": int(time.time())
        }
    
    # 创建新用户
    now = int(time.time())
    user_data = {
        "apple_user_id": apple_user_id,
        "email": email or "",
        "display_name": display_name or "",
        "created_at": now,
        "last_login_at": now
    }
    
    redis.client.hset(user_key, mapping=user_data)
    logger.info(f"New user registered: {user_id}")
    
    return {
        "user_id": user_id,
        **user_data
    }

