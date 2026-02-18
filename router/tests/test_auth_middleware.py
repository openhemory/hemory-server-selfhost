"""
Unit tests for router auth middleware (verify_token)
"""
import pytest
import jwt
import time
from unittest.mock import patch, MagicMock
from fastapi import HTTPException

from app.shared.auth_middleware import verify_token
from app.shared.jwt_utils import generate_access_token


class TestVerifyToken:
    """Tests for the verify_token middleware"""
    
    @pytest.mark.asyncio
    async def test_valid_bearer_token(self, test_rsa_keys):
        """Test that a valid Bearer token returns user_id"""
        token = generate_access_token("user_abc123", "session_001")
        authorization = f"Bearer {token}"
        
        user_id = await verify_token(authorization=authorization)
        
        assert user_id == "user_abc123"
    
    @pytest.mark.asyncio
    async def test_missing_authorization_header(self):
        """Test that missing Authorization header raises 401"""
        with pytest.raises(HTTPException) as exc_info:
            await verify_token(authorization=None)
        
        assert exc_info.value.status_code == 401
        assert exc_info.value.detail["error"] == "MISSING_TOKEN"
    
    @pytest.mark.asyncio
    async def test_invalid_authorization_format(self):
        """Test that non-Bearer authorization raises 401"""
        with pytest.raises(HTTPException) as exc_info:
            await verify_token(authorization="Basic dXNlcjpwYXNz")
        
        assert exc_info.value.status_code == 401
        assert exc_info.value.detail["error"] == "INVALID_AUTH_HEADER"
    
    @pytest.mark.asyncio
    async def test_expired_token(self, test_rsa_keys):
        """Test that expired token raises 401 with TOKEN_EXPIRED"""
        from cryptography.hazmat.primitives import serialization
        from cryptography.hazmat.backends import default_backend
        from app.shared.config import get_config
        
        config = get_config()
        private_key = serialization.load_pem_private_key(
            config.jwt_private_key.encode(),
            password=None,
            backend=default_backend()
        )
        
        payload = {
            "sub": "user_abc123",
            "iss": "hemory-router",
            "aud": "hemory",
            "iat": int(time.time()) - 7200,
            "exp": int(time.time()) - 3600,
            "jti": "test-jti"
        }
        
        token = jwt.encode(payload, private_key, algorithm="RS256")
        
        with pytest.raises(HTTPException) as exc_info:
            await verify_token(authorization=f"Bearer {token}")
        
        assert exc_info.value.status_code == 401
        assert exc_info.value.detail["error"] == "TOKEN_EXPIRED"
    
    @pytest.mark.asyncio
    async def test_invalid_token(self):
        """Test that invalid token raises 401"""
        with pytest.raises(HTTPException) as exc_info:
            await verify_token(authorization="Bearer invalid.token.here")
        
        assert exc_info.value.status_code == 401
        assert exc_info.value.detail["error"] == "INVALID_TOKEN"
    
    @pytest.mark.asyncio
    async def test_token_missing_sub_claim(self, test_rsa_keys):
        """Test that token without 'sub' claim raises 401"""
        from cryptography.hazmat.primitives import serialization
        from cryptography.hazmat.backends import default_backend
        from app.shared.config import get_config
        
        config = get_config()
        private_key = serialization.load_pem_private_key(
            config.jwt_private_key.encode(),
            password=None,
            backend=default_backend()
        )
        
        # Token without 'sub'
        payload = {
            "iss": "hemory-router",
            "aud": "hemory",
            "iat": int(time.time()),
            "exp": int(time.time()) + 3600,
            "jti": "test-jti"
        }
        
        token = jwt.encode(payload, private_key, algorithm="RS256")
        
        with pytest.raises(HTTPException) as exc_info:
            await verify_token(authorization=f"Bearer {token}")
        
        assert exc_info.value.status_code == 401
        assert exc_info.value.detail["error"] == "INVALID_TOKEN"
    
    @pytest.mark.asyncio
    async def test_wrong_issuer(self, test_rsa_keys):
        """Test that token with wrong issuer raises 401"""
        from cryptography.hazmat.primitives import serialization
        from cryptography.hazmat.backends import default_backend
        from app.shared.config import get_config
        
        config = get_config()
        private_key = serialization.load_pem_private_key(
            config.jwt_private_key.encode(),
            password=None,
            backend=default_backend()
        )
        
        payload = {
            "sub": "user_abc123",
            "iss": "wrong-issuer",
            "aud": "hemory",
            "iat": int(time.time()),
            "exp": int(time.time()) + 3600,
            "jti": "test-jti"
        }
        
        token = jwt.encode(payload, private_key, algorithm="RS256")
        
        with pytest.raises(HTTPException) as exc_info:
            await verify_token(authorization=f"Bearer {token}")
        
        assert exc_info.value.status_code == 401
        assert exc_info.value.detail["error"] == "INVALID_TOKEN"
    
    @pytest.mark.asyncio
    async def test_wrong_audience(self, test_rsa_keys):
        """Test that token with wrong audience raises 401"""
        from cryptography.hazmat.primitives import serialization
        from cryptography.hazmat.backends import default_backend
        from app.shared.config import get_config
        
        config = get_config()
        private_key = serialization.load_pem_private_key(
            config.jwt_private_key.encode(),
            password=None,
            backend=default_backend()
        )
        
        payload = {
            "sub": "user_abc123",
            "iss": "hemory-router",
            "aud": "wrong-audience",
            "iat": int(time.time()),
            "exp": int(time.time()) + 3600,
            "jti": "test-jti"
        }
        
        token = jwt.encode(payload, private_key, algorithm="RS256")
        
        with pytest.raises(HTTPException) as exc_info:
            await verify_token(authorization=f"Bearer {token}")
        
        assert exc_info.value.status_code == 401
        assert exc_info.value.detail["error"] == "INVALID_AUDIENCE"
    
    @pytest.mark.asyncio
    async def test_jwt_config_error(self, test_rsa_keys, monkeypatch):
        """Test that JWT config error raises 500"""
        # Patch at the import location in auth_middleware module
        import app.shared.auth_middleware as middleware_module
        
        def mock_verify(token):
            raise ValueError("JWT_PUBLIC_KEY not configured")
        
        monkeypatch.setattr(middleware_module, "verify_access_token", mock_verify)
        
        # Use a properly formatted JWT so it gets past initial parsing
        token = generate_access_token("user_abc123", "session_001")
        
        with pytest.raises(HTTPException) as exc_info:
            await verify_token(authorization=f"Bearer {token}")
        
        assert exc_info.value.status_code == 500
        assert exc_info.value.detail["error"] == "AUTH_CONFIG_ERROR"
