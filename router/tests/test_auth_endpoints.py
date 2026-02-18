"""
Unit tests for auth API endpoints: login, refresh, logout, session
"""
import pytest
import jwt as pyjwt
import json
import time
import hashlib
import secrets
from unittest.mock import patch, MagicMock, AsyncMock

from app.shared.jwt_utils import generate_access_token


@pytest.fixture
def mock_redis_service(mock_redis, monkeypatch):
    """Setup RedisService with mock Redis"""
    from app.shared.redis import RedisService
    monkeypatch.setattr(RedisService, "_client", mock_redis)
    monkeypatch.setattr(RedisService, "_instance", None)
    return RedisService()


@pytest.fixture
def auth_headers(test_rsa_keys):
    """Generate valid auth headers for testing"""
    token = generate_access_token("user_abc123", "session_001")
    return {"Authorization": f"Bearer {token}"}


class TestAppleLoginNewEndpoint:
    """Tests for POST /auth/apple-login"""
    
    @pytest.mark.asyncio
    async def test_successful_login(self, mock_redis_service, mock_redis, test_rsa_keys):
        """Test successful Apple login flow"""
        from app.auth.api import apple_login
        from app.auth.models import AppleLoginRequest
        
        request = AppleLoginRequest(
            identity_token="fake.identity.token",
            display_name="Test User",
            email="test@privaterelay.appleid.com"
        )
        
        # Mock Apple verifier
        mock_verifier = AsyncMock()
        mock_verifier.verify_identity_token.return_value = {
            "sub": "001234.test.apple.user",
            "email": "test@privaterelay.appleid.com"
        }
        
        with patch("app.auth.api.get_apple_verifier", return_value=mock_verifier):
            response = await apple_login(request)
        
        assert response.access_token is not None
        assert response.refresh_token.startswith("hrt_")
        assert response.token_type == "Bearer"
        assert response.expires_in == 900
        assert response.user_id is not None
        assert len(response.user_id) == 16  # SHA-256 first 16 hex chars
    
    @pytest.mark.asyncio
    async def test_login_creates_user_record(self, mock_redis_service, mock_redis, test_rsa_keys):
        """Test that login creates a user record in Redis"""
        from app.auth.api import apple_login
        from app.auth.models import AppleLoginRequest
        
        request = AppleLoginRequest(
            identity_token="fake.identity.token",
            display_name="Bruce",
            email="bruce@privaterelay.appleid.com"
        )
        
        mock_verifier = AsyncMock()
        mock_verifier.verify_identity_token.return_value = {
            "sub": "001234.unique.apple.user"
        }
        
        with patch("app.auth.api.get_apple_verifier", return_value=mock_verifier):
            response = await apple_login(request)
        
        # Verify user record exists
        user_data = mock_redis.hgetall(f"user:{response.user_id}")
        assert user_data["apple_user_id"] == "001234.unique.apple.user"
        assert user_data["display_name"] == "Bruce"
    
    @pytest.mark.asyncio
    async def test_login_creates_auth_session(self, mock_redis_service, mock_redis, test_rsa_keys):
        """Test that login creates an auth session"""
        from app.auth.api import apple_login
        from app.auth.models import AppleLoginRequest
        
        request = AppleLoginRequest(identity_token="fake.identity.token")
        
        mock_verifier = AsyncMock()
        mock_verifier.verify_identity_token.return_value = {
            "sub": "001234.test.apple.user"
        }
        
        with patch("app.auth.api.get_apple_verifier", return_value=mock_verifier):
            response = await apple_login(request)
        
        # Verify auth session exists for user
        user_sessions = mock_redis.smembers(f"user_sessions:{response.user_id}")
        assert len(user_sessions) == 1
    
    @pytest.mark.asyncio
    async def test_login_stores_refresh_token(self, mock_redis_service, mock_redis, test_rsa_keys):
        """Test that login stores a refresh token"""
        from app.auth.api import apple_login
        from app.auth.models import AppleLoginRequest
        
        request = AppleLoginRequest(identity_token="fake.identity.token")
        
        mock_verifier = AsyncMock()
        mock_verifier.verify_identity_token.return_value = {
            "sub": "001234.test.apple.user"
        }
        
        with patch("app.auth.api.get_apple_verifier", return_value=mock_verifier):
            response = await apple_login(request)
        
        # Verify refresh token stored
        refresh_hash = hashlib.sha256(response.refresh_token.encode()).hexdigest()
        token_data = mock_redis.hgetall(f"refresh_token:{refresh_hash}")
        assert token_data["user_id"] == response.user_id
    
    @pytest.mark.asyncio
    async def test_login_invalid_identity_token(self, mock_redis_service, test_rsa_keys):
        """Test login with invalid identity token"""
        from app.auth.api import apple_login
        from app.auth.models import AppleLoginRequest
        from fastapi import HTTPException
        
        request = AppleLoginRequest(identity_token="invalid.token")
        
        mock_verifier = AsyncMock()
        mock_verifier.verify_identity_token.side_effect = ValueError("Invalid identity token")
        
        with patch("app.auth.api.get_apple_verifier", return_value=mock_verifier):
            with pytest.raises(HTTPException) as exc_info:
                await apple_login(request)
            
            assert exc_info.value.status_code == 401  # Now returns 401 for ValueError
    
    @pytest.mark.asyncio
    async def test_login_missing_sub_in_identity_token(self, mock_redis_service, test_rsa_keys):
        """Test login when identity token has no 'sub' claim"""
        from app.auth.api import apple_login
        from app.auth.models import AppleLoginRequest
        from fastapi import HTTPException
        
        request = AppleLoginRequest(identity_token="fake.token")
        
        mock_verifier = AsyncMock()
        mock_verifier.verify_identity_token.return_value = {
            "email": "test@test.com"
            # Missing "sub"
        }
        
        with patch("app.auth.api.get_apple_verifier", return_value=mock_verifier):
            with pytest.raises(HTTPException) as exc_info:
                await apple_login(request)
            
            assert exc_info.value.status_code == 401
    
    @pytest.mark.asyncio
    async def test_login_whitelist_blocked(self, mock_redis_service, mock_redis, test_rsa_keys, monkeypatch):
        """Test login blocked by whitelist"""
        from app.auth.api import apple_login, config
        from app.auth.models import AppleLoginRequest
        from fastapi import HTTPException
        
        # Enable whitelist
        monkeypatch.setattr(config, "auth_whitelist_enabled", True)
        
        # Whitelist does NOT contain our user
        mock_redis.sets["auth:whitelist"] = {"other_user_id"}
        
        request = AppleLoginRequest(identity_token="fake.token")
        
        mock_verifier = AsyncMock()
        mock_verifier.verify_identity_token.return_value = {
            "sub": "001234.blocked.user"
        }
        
        with patch("app.auth.api.get_apple_verifier", return_value=mock_verifier):
            with pytest.raises(HTTPException) as exc_info:
                await apple_login(request)
            
            assert exc_info.value.status_code == 403
        
        # Restore
        monkeypatch.setattr(config, "auth_whitelist_enabled", False)
    
    @pytest.mark.asyncio
    async def test_login_config_error_returns_500(self, mock_redis_service, test_rsa_keys):
        """Test that server configuration error (e.g. empty APPLE_BUNDLE_ID) returns 500, not 401"""
        from app.auth.api import apple_login
        from app.auth.models import AppleLoginRequest
        from fastapi import HTTPException
        
        request = AppleLoginRequest(identity_token="fake.token")
        
        # Simulate apple_verifier raising RuntimeError for config issue
        mock_verifier = AsyncMock()
        mock_verifier.verify_identity_token.side_effect = RuntimeError(
            "Server configuration error: APPLE_BUNDLE_ID must contain at least one valid Bundle ID"
        )
        
        with patch("app.auth.api.get_apple_verifier", return_value=mock_verifier):
            with pytest.raises(HTTPException) as exc_info:
                await apple_login(request)
            
            assert exc_info.value.status_code == 500
            assert exc_info.value.detail["error"] == "SERVER_CONFIGURATION_ERROR"
    
    @pytest.mark.asyncio
    async def test_login_value_error_returns_401_not_500(self, mock_redis_service, test_rsa_keys):
        """Test that token verification ValueError returns 401, not 500"""
        from app.auth.api import apple_login
        from app.auth.models import AppleLoginRequest
        from fastapi import HTTPException
        
        request = AppleLoginRequest(identity_token="fake.token")
        
        mock_verifier = AsyncMock()
        mock_verifier.verify_identity_token.side_effect = ValueError("Identity token audience mismatch")
        
        with patch("app.auth.api.get_apple_verifier", return_value=mock_verifier):
            with pytest.raises(HTTPException) as exc_info:
                await apple_login(request)
            
            assert exc_info.value.status_code == 401
            assert exc_info.value.detail["error"] == "INVALID_AUDIENCE"
    
    @pytest.mark.asyncio
    async def test_login_apple_service_unavailable_returns_503(self, mock_redis_service, test_rsa_keys):
        """Test that Apple service failure (JWKS fetch timeout) returns 503, not 401"""
        from app.auth.api import apple_login
        from app.auth.models import AppleLoginRequest
        from app.auth.apple_verifier import AppleServiceError
        from fastapi import HTTPException
        
        request = AppleLoginRequest(identity_token="fake.token")
        
        mock_verifier = AsyncMock()
        mock_verifier.verify_identity_token.side_effect = AppleServiceError("Failed to fetch Apple JWKS: timeout")
        
        with patch("app.auth.api.get_apple_verifier", return_value=mock_verifier):
            with pytest.raises(HTTPException) as exc_info:
                await apple_login(request)
            
            assert exc_info.value.status_code == 503
            assert exc_info.value.detail["error"] == "APPLE_SERVICE_UNAVAILABLE"


class TestRefreshEndpoint:
    """Tests for POST /auth/refresh"""
    
    @pytest.mark.asyncio
    async def test_successful_refresh(self, mock_redis_service, mock_redis, test_rsa_keys):
        """Test successful token refresh with rotation"""
        from app.auth.api import refresh_token
        from app.auth.models import RefreshTokenRequest
        
        user_id = "user_abc123"
        session_id = "session_001"
        
        # Setup: create session and store refresh token
        original_token = f"hrt_{secrets.token_urlsafe(48)}"
        original_hash = hashlib.sha256(original_token.encode()).hexdigest()
        
        mock_redis_service.create_auth_session(
            session_id=session_id,
            user_id=user_id,
            refresh_token_hash=original_hash
        )
        
        mock_redis_service.store_refresh_token(
            token_hash=original_hash,
            user_id=user_id,
            session_id=session_id
        )
        
        request = RefreshTokenRequest(refresh_token=original_token)
        response = await refresh_token(request)
        
        assert response.access_token is not None
        assert response.refresh_token != original_token  # New token
        assert response.refresh_token.startswith("hrt_")
        assert response.token_type == "Bearer"
        assert response.expires_in == 900
        assert response.user_id == user_id
    
    @pytest.mark.asyncio
    async def test_refresh_rotates_token(self, mock_redis_service, mock_redis, test_rsa_keys):
        """Test that refresh rotates the token (old becomes invalid)"""
        from app.auth.api import refresh_token
        from app.auth.models import RefreshTokenRequest
        
        user_id = "user_abc123"
        session_id = "session_001"
        
        original_token = f"hrt_{secrets.token_urlsafe(48)}"
        original_hash = hashlib.sha256(original_token.encode()).hexdigest()
        
        mock_redis_service.create_auth_session(
            session_id=session_id,
            user_id=user_id,
            refresh_token_hash=original_hash
        )
        
        mock_redis_service.store_refresh_token(
            token_hash=original_hash,
            user_id=user_id,
            session_id=session_id
        )
        
        request = RefreshTokenRequest(refresh_token=original_token)
        await refresh_token(request)
        
        # Old token should be marked as used
        old_data = mock_redis.hgetall(f"refresh_token:{original_hash}")
        assert old_data.get("used") == "true"
    
    @pytest.mark.asyncio
    async def test_refresh_with_invalid_token(self, mock_redis_service, test_rsa_keys):
        """Test refresh with non-existent token"""
        from app.auth.api import refresh_token
        from app.auth.models import RefreshTokenRequest
        from fastapi import HTTPException
        
        request = RefreshTokenRequest(refresh_token="hrt_nonexistent_token")
        
        with pytest.raises(HTTPException) as exc_info:
            await refresh_token(request)
        
        assert exc_info.value.status_code == 401
    
    @pytest.mark.asyncio
    async def test_refresh_detects_token_reuse(self, mock_redis_service, mock_redis, test_rsa_keys):
        """Test that reusing an already-used refresh token is detected"""
        from app.auth.api import refresh_token
        from app.auth.models import RefreshTokenRequest
        from fastapi import HTTPException
        
        user_id = "user_abc123"
        session_id = "session_001"
        
        original_token = f"hrt_{secrets.token_urlsafe(48)}"
        original_hash = hashlib.sha256(original_token.encode()).hexdigest()
        
        mock_redis_service.create_auth_session(
            session_id=session_id,
            user_id=user_id,
            refresh_token_hash=original_hash
        )
        
        mock_redis_service.store_refresh_token(
            token_hash=original_hash,
            user_id=user_id,
            session_id=session_id
        )
        
        # First refresh — should succeed
        request = RefreshTokenRequest(refresh_token=original_token)
        await refresh_token(request)
        
        # Second refresh with same token — should detect reuse
        with pytest.raises(HTTPException) as exc_info:
            await refresh_token(request)
        
        assert exc_info.value.status_code == 401
        assert "TOKEN_REUSE_DETECTED" in str(exc_info.value.detail)
    
    @pytest.mark.asyncio
    async def test_refresh_with_expired_session(self, mock_redis_service, mock_redis, test_rsa_keys):
        """Test refresh when auth session has expired"""
        from app.auth.api import refresh_token
        from app.auth.models import RefreshTokenRequest
        from fastapi import HTTPException
        
        user_id = "user_abc123"
        session_id = "session_expired"
        
        original_token = f"hrt_{secrets.token_urlsafe(48)}"
        original_hash = hashlib.sha256(original_token.encode()).hexdigest()
        
        # Store refresh token but DON'T create session (simulating expired session)
        mock_redis_service.store_refresh_token(
            token_hash=original_hash,
            user_id=user_id,
            session_id=session_id
        )
        
        request = RefreshTokenRequest(refresh_token=original_token)
        
        with pytest.raises(HTTPException) as exc_info:
            await refresh_token(request)
        
        assert exc_info.value.status_code == 401
        assert "SESSION_NOT_FOUND" in str(exc_info.value.detail)


class TestLogoutEndpoint:
    """Tests for DELETE /auth/logout"""
    
    @pytest.mark.asyncio
    async def test_successful_logout(self, mock_redis_service, mock_redis, test_rsa_keys):
        """Test successful logout"""
        from app.auth.api import logout
        
        user_id = "user_abc123"
        
        # Setup: create session and refresh token
        session_id = "session_001"
        token_hash = hashlib.sha256(b"test_token").hexdigest()
        
        mock_redis_service.create_auth_session(
            session_id=session_id,
            user_id=user_id,
            refresh_token_hash=token_hash
        )
        
        mock_redis_service.store_refresh_token(
            token_hash=token_hash,
            user_id=user_id,
            session_id=session_id
        )
        
        # Logout
        result = await logout(user_id=user_id)
        
        assert result is None  # 204 No Content
        
        # Verify sessions deleted
        user_sessions = mock_redis.smembers(f"user_sessions:{user_id}")
        assert len(user_sessions) == 0
    
    @pytest.mark.asyncio
    async def test_logout_is_idempotent(self, mock_redis_service, test_rsa_keys):
        """Test that logout is idempotent (no error if already logged out)"""
        from app.auth.api import logout
        
        # Logout without any existing session
        result = await logout(user_id="user_no_session")
        assert result is None


class TestGetAuthSessionEndpoint:
    """Tests for GET /auth/session"""
    
    @pytest.mark.asyncio
    async def test_get_active_session(self, mock_redis_service, mock_redis, test_rsa_keys):
        """Test getting an active auth session"""
        from app.auth.api import get_auth_session
        
        user_id = "user_abc123"
        session_id = "session_001"
        
        mock_redis_service.create_auth_session(
            session_id=session_id,
            user_id=user_id
        )
        
        response = await get_auth_session(user_id=user_id)
        
        assert response.user_id == user_id
        assert response.created_at > 0
        assert response.last_active_at > 0
    
    @pytest.mark.asyncio
    async def test_get_session_not_found(self, mock_redis_service, test_rsa_keys):
        """Test getting session when none exists"""
        from app.auth.api import get_auth_session
        from fastapi import HTTPException
        
        with pytest.raises(HTTPException) as exc_info:
            await get_auth_session(user_id="user_no_session")
        
        assert exc_info.value.status_code == 404
