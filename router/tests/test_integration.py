"""
Integration test: complete login → API call → refresh → logout flow

Tests the full authentication lifecycle using mocked Redis and Apple verifier.
"""
import pytest
import jwt
import json
import time
import hashlib
import secrets
from unittest.mock import patch, MagicMock, AsyncMock

from app.shared.jwt_utils import generate_access_token, verify_access_token, get_jwks
from app.shared.auth_middleware import verify_token
from app.auth.services import map_apple_user_id_to_internal, get_or_create_user
from app.shared.redis import RedisService


@pytest.fixture
def redis_service(mock_redis, monkeypatch):
    """Create RedisService with mocked Redis client"""
    monkeypatch.setattr(RedisService, "_client", mock_redis)
    monkeypatch.setattr(RedisService, "_instance", None)
    service = RedisService.__new__(RedisService)
    service.__class__._client = mock_redis
    return service


class TestFullAuthLifecycle:
    """Integration test: login → authenticated API call → refresh → logout"""
    
    @pytest.mark.asyncio
    async def test_complete_auth_flow(self, redis_service, mock_redis, test_rsa_keys):
        """
        Full lifecycle:
        1. Apple login → get access + refresh tokens
        2. Use access token to make authenticated API call
        3. Refresh tokens (rotation)
        4. Use new access token
        5. Logout
        6. Verify tokens are invalidated
        """
        from app.auth.api import apple_login, refresh_token, logout, get_auth_session
        from app.auth.models import AppleLoginRequest, RefreshTokenRequest
        
        # ── Step 1: Apple Login ──────────────────────────────────
        
        apple_user_id = "001234.integration.test.user"
        
        login_request = AppleLoginRequest(
            identity_token="fake.identity.token",
            display_name="Integration Test User",
            email="integration@privaterelay.appleid.com"
        )
        
        mock_verifier = AsyncMock()
        mock_verifier.verify_identity_token.return_value = {
            "sub": apple_user_id,
            "email": "integration@privaterelay.appleid.com"
        }
        
        with patch("app.auth.api.get_apple_verifier", return_value=mock_verifier):
            login_response = await apple_login(login_request)
        
        assert login_response.access_token is not None
        assert login_response.refresh_token.startswith("hrt_")
        assert login_response.user_id is not None
        
        user_id = login_response.user_id
        access_token_1 = login_response.access_token
        refresh_token_1 = login_response.refresh_token
        
        # Verify user_id is correct mapping
        expected_user_id = map_apple_user_id_to_internal(apple_user_id)
        assert user_id == expected_user_id
        
        # Verify user record was created
        user_data = mock_redis.hgetall(f"user:{user_id}")
        assert user_data["apple_user_id"] == apple_user_id
        assert user_data["display_name"] == "Integration Test User"
        
        # ── Step 2: Authenticated API Call ───────────────────────
        
        # Verify the access token works with the middleware
        authenticated_user_id = await verify_token(
            authorization=f"Bearer {access_token_1}"
        )
        assert authenticated_user_id == user_id
        
        # Verify JWT claims
        payload = verify_access_token(access_token_1)
        assert payload["sub"] == user_id
        assert payload["iss"] == "hemory-router"
        assert payload["aud"] == "hemory"
        
        # ── Step 3: Get Auth Session ─────────────────────────────
        
        session_response = await get_auth_session(user_id=user_id)
        assert session_response.user_id == user_id
        assert session_response.created_at > 0
        
        # ── Step 4: Refresh Tokens ───────────────────────────────
        
        refresh_request = RefreshTokenRequest(refresh_token=refresh_token_1)
        refresh_response = await refresh_token(refresh_request)
        
        assert refresh_response.access_token is not None
        assert refresh_response.refresh_token != refresh_token_1  # Rotated
        assert refresh_response.refresh_token.startswith("hrt_")
        assert refresh_response.user_id == user_id
        
        access_token_2 = refresh_response.access_token
        refresh_token_2 = refresh_response.refresh_token
        
        # ── Step 5: Use New Access Token ─────────────────────────
        
        authenticated_user_id_2 = await verify_token(
            authorization=f"Bearer {access_token_2}"
        )
        assert authenticated_user_id_2 == user_id
        
        # ── Step 6: Old Refresh Token is Invalid (Reuse Detection) ──
        
        from fastapi import HTTPException
        
        old_refresh_request = RefreshTokenRequest(refresh_token=refresh_token_1)
        with pytest.raises(HTTPException) as exc_info:
            await refresh_token(old_refresh_request)
        
        assert exc_info.value.status_code == 401
        assert "TOKEN_REUSE_DETECTED" in str(exc_info.value.detail)
        
        # ── Step 7: Logout ───────────────────────────────────────
        
        await logout(user_id=user_id)
        
        # Verify sessions are cleaned up
        user_sessions = mock_redis.smembers(f"user_sessions:{user_id}")
        assert len(user_sessions) == 0
    
    @pytest.mark.asyncio
    async def test_multiple_login_sessions(self, redis_service, mock_redis, test_rsa_keys):
        """
        Test that a user can have multiple login sessions (e.g., multiple devices)
        """
        from app.auth.api import apple_login
        from app.auth.models import AppleLoginRequest
        
        apple_user_id = "001234.multi.device.user"
        
        mock_verifier = AsyncMock()
        mock_verifier.verify_identity_token.return_value = {
            "sub": apple_user_id
        }
        
        # Login from "device 1"
        request1 = AppleLoginRequest(identity_token="device1.token")
        with patch("app.auth.api.get_apple_verifier", return_value=mock_verifier):
            response1 = await apple_login(request1)
        
        # Login from "device 2"
        request2 = AppleLoginRequest(identity_token="device2.token")
        with patch("app.auth.api.get_apple_verifier", return_value=mock_verifier):
            response2 = await apple_login(request2)
        
        # Both should have same user_id
        assert response1.user_id == response2.user_id
        
        # Both access tokens should be valid
        user_id_1 = await verify_token(authorization=f"Bearer {response1.access_token}")
        user_id_2 = await verify_token(authorization=f"Bearer {response2.access_token}")
        assert user_id_1 == user_id_2
        
        # Both should have different refresh tokens
        assert response1.refresh_token != response2.refresh_token
    
    @pytest.mark.asyncio
    async def test_jwt_token_works_with_jwks_public_key(self, test_rsa_keys):
        """
        Test that tokens issued by router can be verified using the JWKS public key.
        This simulates what vault's JWTVerifier does.
        """
        import json as json_mod
        from jwt.algorithms import RSAAlgorithm
        
        # 1. Router issues a token
        access_token = generate_access_token("user_abc123", "session_int_001")
        
        # 2. Router exposes JWKS
        jwks = get_jwks()
        
        # 3. Extract public key from JWKS (as vault would do)
        key_data = jwks["keys"][0]
        public_key = RSAAlgorithm.from_jwk(json_mod.dumps(key_data))
        
        # 4. Verify the token using the JWKS public key
        payload = jwt.decode(
            access_token,
            public_key,
            algorithms=["RS256"],
            audience="hemory",
            issuer="hemory-router"
        )
        
        assert payload["sub"] == "user_abc123"
        assert payload["iss"] == "hemory-router"
        assert payload["aud"] == "hemory"


class TestUserIdentityMapping:
    """Tests for user identity mapping consistency"""
    
    def test_apple_user_id_mapping_is_deterministic(self):
        """Test that same Apple User ID always maps to same internal user_id"""
        apple_id = "001234.test.apple.user"
        
        user_id_1 = map_apple_user_id_to_internal(apple_id)
        user_id_2 = map_apple_user_id_to_internal(apple_id)
        
        assert user_id_1 == user_id_2
    
    def test_different_apple_ids_map_to_different_user_ids(self):
        """Test that different Apple User IDs map to different internal user_ids"""
        user_id_1 = map_apple_user_id_to_internal("001234.user.one")
        user_id_2 = map_apple_user_id_to_internal("005678.user.two")
        
        assert user_id_1 != user_id_2
    
    def test_user_id_is_16_hex_chars(self):
        """Test that internal user_id is 16 hex characters"""
        user_id = map_apple_user_id_to_internal("001234.test.user")
        
        assert len(user_id) == 16
        assert all(c in "0123456789abcdef" for c in user_id)
    
    def test_user_id_is_sha256_prefix(self):
        """Test that user_id is SHA-256 prefix of Apple User ID"""
        apple_id = "001234.test.user"
        expected = hashlib.sha256(apple_id.encode()).hexdigest()[:16]
        
        user_id = map_apple_user_id_to_internal(apple_id)
        
        assert user_id == expected


class TestTokenSecurityProperties:
    """Tests for security properties of the token system"""
    
    def test_access_token_is_rs256(self, test_rsa_keys):
        """Test that access tokens use RS256 algorithm"""
        token = generate_access_token("user_abc123", "session_sec_001")
        header = jwt.get_unverified_header(token)
        
        assert header["alg"] == "RS256"
    
    def test_refresh_token_is_opaque(self):
        """Test that refresh tokens are opaque (not JWT)"""
        refresh_token = f"hrt_{secrets.token_urlsafe(48)}"
        
        assert refresh_token.startswith("hrt_")
        
        # Should NOT be decodable as JWT
        with pytest.raises(Exception):
            jwt.decode(refresh_token, options={"verify_signature": False})
    
    def test_refresh_token_hash_is_stored_not_raw(self, redis_service, mock_redis):
        """Test that refresh token hash is stored, not the raw token"""
        raw_token = f"hrt_{secrets.token_urlsafe(48)}"
        token_hash = hashlib.sha256(raw_token.encode()).hexdigest()
        
        redis_service.store_refresh_token(
            token_hash=token_hash,
            user_id="user_abc123",
            session_id="session_001"
        )
        
        # Raw token should NOT appear in Redis
        all_keys = list(mock_redis.data.keys())
        for key in all_keys:
            assert raw_token not in str(key)
            value = mock_redis.data[key]
            if isinstance(value, dict):
                for v in value.values():
                    assert raw_token not in str(v)
    
    def test_jwks_only_exposes_public_key(self, test_rsa_keys):
        """Test that JWKS endpoint only exposes public key material"""
        jwks = get_jwks()
        key = jwks["keys"][0]
        
        # Should have public key fields
        assert "n" in key
        assert "e" in key
        
        # Should NOT have private key fields
        assert "d" not in key
        assert "p" not in key
        assert "q" not in key
        assert "dp" not in key
        assert "dq" not in key
        assert "qi" not in key
