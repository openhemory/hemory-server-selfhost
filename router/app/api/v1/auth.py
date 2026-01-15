"""
Authentication API - Apple ID 登录
"""
from fastapi import APIRouter, HTTPException, status
from pydantic import BaseModel
from typing import Optional, Dict, Any
import time
import hashlib
import hmac
import base64

from app.config import get_config
from app.services.redis_service import RedisService
from app.utils.logger import setup_logger

router = APIRouter(prefix="/auth", tags=["Authentication"])
redis_service = RedisService()
logger = setup_logger("api.auth")


class AppleLoginRequest(BaseModel):
    appleUserId: str
    deviceInfo: Optional[Dict[str, Any]] = None
    language: str = "zh-CN"
    apiVersion: str = "2.0"


class AppleLoginResponse(BaseModel):
    token: str
    userId: str
    expiresAt: str


def generate_token(user_id: str) -> str:
    """生成 HMAC-SHA256 签名的 Token"""
    config = get_config()
    timestamp = str(int(time.time()))
    payload = f"{user_id}:{timestamp}"
    signature = hmac.new(
        config.token_secret.encode(),
        payload.encode(),
        hashlib.sha256
    ).hexdigest()
    token_data = f"{payload}:{signature}"
    return base64.b64encode(token_data.encode()).decode()


@router.post("/apple-login", response_model=AppleLoginResponse)
async def apple_login(request: AppleLoginRequest):
    """
    Apple ID 白名单认证
    
    - Apple User ID 必须以 '00' 开头
    - Token 有效期 24 小时，滑动过期
    """
    logger.info(f"Apple login attempt: {request.appleUserId[:10]}...")
    
    config = get_config()
    
    # 验证 Apple User ID 格式
    if not request.appleUserId.startswith("00"):
        logger.warning(f"Invalid Apple User ID format: {request.appleUserId[:10]}...")
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid Apple User ID format"
        )
    
    # 检查是否已有 token
    existing_token = redis_service.get_user_token(request.appleUserId)
    if existing_token:
        # 延长现有 token 的过期时间
        redis_service.get_user_id_by_token(existing_token, extend_ttl=True)
        logger.info(f"Extended existing token for user: {request.appleUserId[:10]}...")
        
        # 更新语言偏好
        redis_service.store_user_language(request.appleUserId, request.language)
        
        return AppleLoginResponse(
            token=existing_token,
            userId=request.appleUserId,
            expiresAt="2099-12-31T23:59:59Z"
        )
    
    # 生成新 token
    token = generate_token(request.appleUserId)
    
    # 存储 token 映射
    redis_service.store_token(token, request.appleUserId)
    redis_service.store_user_token(request.appleUserId, token)
    redis_service.store_user_language(request.appleUserId, request.language)
    
    # 记录登录日志
    if request.deviceInfo:
        redis_service.log_login(request.appleUserId, request.deviceInfo)
    
    logger.info(f"New token generated for user: {request.appleUserId[:10]}...")
    
    return AppleLoginResponse(
        token=token,
        userId=request.appleUserId,
        expiresAt="2099-12-31T23:59:59Z"
    )
