"""
Authentication Middleware — JWT 本地验证 (RS256)
"""
import jwt as pyjwt
from fastapi import HTTPException, Header, status

from app.shared.jwt_utils import verify_access_token
from app.shared.logger import setup_logger

logger = setup_logger("auth.middleware")


async def verify_token(authorization: str | None = Header(None)) -> str:
    """
    验证 Bearer Token (JWT RS256) 并返回 user_id
    
    - 使用 RSA 公钥本地验证，不依赖 Redis
    - 验证 iss、aud、exp、签名
    """
    if not authorization:
        logger.warning("Missing Authorization header")
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={"error": "MISSING_TOKEN", "message": "Missing Authorization header"}
        )
    
    if not authorization.startswith("Bearer "):
        logger.warning("Invalid Authorization format")
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={"error": "INVALID_AUTH_HEADER", "message": "Authorization header must start with 'Bearer '"}
        )
    
    token = authorization[7:]  # Remove "Bearer " prefix
    
    try:
        payload = verify_access_token(token)
        user_id = payload.get("sub")
        
        if not user_id:
            logger.warning("Token missing 'sub' claim")
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail={"error": "INVALID_TOKEN", "message": "Token missing user identity"}
            )
        
        logger.debug(f"Token verified for user: {user_id[:10]}...")
        return user_id
        
    except pyjwt.ExpiredSignatureError:
        logger.warning("Access token expired")
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={"error": "TOKEN_EXPIRED", "message": "Access token has expired"}
        )
    except pyjwt.InvalidAudienceError:
        logger.warning("Access token audience mismatch")
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={"error": "INVALID_AUDIENCE", "message": "Token audience mismatch"}
        )
    except pyjwt.InvalidIssuerError:
        logger.warning("Access token issuer mismatch")
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={"error": "INVALID_TOKEN", "message": "Token issuer mismatch"}
        )
    except pyjwt.InvalidTokenError as e:
        logger.warning(f"Invalid access token: {e}")
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={"error": "INVALID_TOKEN", "message": "Invalid access token"}
        )
    except ValueError as e:
        logger.error(f"JWT configuration error: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail={"error": "AUTH_CONFIG_ERROR", "message": "Authentication service misconfigured"}
        )
