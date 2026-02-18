"""Unit tests for Vault JWT authentication middleware."""

from __future__ import annotations

import time
from unittest.mock import MagicMock, patch

import jwt
import pytest
from fastapi import HTTPException

from hemory_vault.shared.auth_middleware import verify_jwt_token
from hemory_vault.shared.jwt_verifier import (
    JWKSFetchError,
    JWTVerifier,
    get_jwt_verifier,
    init_jwt_verifier,
)


@pytest.fixture
def test_rsa_keys():
    """Generate RSA key pair for testing"""
    from cryptography.hazmat.primitives.asymmetric import rsa
    from cryptography.hazmat.backends import default_backend
    
    private_key = rsa.generate_private_key(
        public_exponent=65537,
        key_size=2048,
        backend=default_backend()
    )
    
    public_key = private_key.public_key()
    public_numbers = public_key.public_numbers()
    
    # Convert to base64url for JWK
    import base64
    def int_to_base64url(n: int) -> str:
        byte_length = (n.bit_length() + 7) // 8
        n_bytes = n.to_bytes(byte_length, byteorder='big')
        return base64.urlsafe_b64encode(n_bytes).decode().rstrip('=')
    
    jwk = {
        "kty": "RSA",
        "kid": "hemory-2024-01",
        "use": "sig",
        "alg": "RS256",
        "n": int_to_base64url(public_numbers.n),
        "e": int_to_base64url(public_numbers.e)
    }
    
    return {
        "private_key": private_key,
        "public_key": public_key,
        "jwk": jwk
    }


@pytest.fixture
def jwt_verifier(test_rsa_keys):
    """Create JWTVerifier instance with mocked JWKS fetch"""
    jwks = {"keys": [test_rsa_keys["jwk"]]}
    
    verifier = JWTVerifier("http://router:8033/api/v1/auth/.well-known/jwks.json")
    
    # Mock the fetch to always return our test JWKS
    verifier._fetch_jwks = MagicMock(return_value=jwks)
    verifier.get_public_key()  # Initialize
    
    return verifier


class TestJWTVerifier:
    """Tests for JWTVerifier class"""
    
    def test_fetch_jwks_success(self, test_rsa_keys):
        """Test fetching JWKS from router"""
        jwks = {"keys": [test_rsa_keys["jwk"]]}
        
        verifier = JWTVerifier("http://router:8033/api/v1/auth/.well-known/jwks.json")
        
        with patch("httpx.get") as mock_get:
            mock_response = MagicMock()
            mock_response.json.return_value = jwks
            mock_response.raise_for_status = MagicMock()
            mock_get.return_value = mock_response
            
            result = verifier._fetch_jwks()
            
            assert result == jwks
    
    def test_fetch_jwks_failure(self):
        """Test JWKS fetch failure raises JWKSFetchError"""
        verifier = JWTVerifier("http://router:8033/api/v1/auth/.well-known/jwks.json")
        
        with patch("httpx.get", side_effect=Exception("Network error")):
            with pytest.raises(JWKSFetchError, match="Failed to fetch JWKS"):
                verifier._fetch_jwks()
    
    def test_extract_public_key(self, test_rsa_keys):
        """Test extracting public key from JWKS"""
        jwks = {"keys": [test_rsa_keys["jwk"]]}
        
        verifier = JWTVerifier("http://router:8033/api/v1/auth/.well-known/jwks.json")
        verifier._cache_all_keys(jwks)
        
        # Verify key was cached
        assert len(verifier._public_keys) == 1
    
    def test_get_public_key_caches(self, test_rsa_keys):
        """Test that public key is cached"""
        jwks = {"keys": [test_rsa_keys["jwk"]]}
        
        verifier = JWTVerifier("http://router:8033/api/v1/auth/.well-known/jwks.json")
        
        with patch.object(verifier, "_fetch_jwks", return_value=jwks) as mock_fetch:
            # First call
            key1 = verifier.get_public_key()
            # Second call (should use cache)
            key2 = verifier.get_public_key()
            
            assert key1 == key2
            assert mock_fetch.call_count == 1  # Only fetched once
    
    def test_get_public_key_force_refresh(self, test_rsa_keys):
        """Test force refreshing public key"""
        jwks = {"keys": [test_rsa_keys["jwk"]]}
        
        verifier = JWTVerifier("http://router:8033/api/v1/auth/.well-known/jwks.json")
        
        with patch.object(verifier, "_fetch_jwks", return_value=jwks) as mock_fetch:
            verifier.get_public_key()
            verifier.get_public_key(force_refresh=True)
            
            assert mock_fetch.call_count == 2
    
    def test_verify_valid_token(self, jwt_verifier, test_rsa_keys):
        """Test verifying a valid JWT token"""
        payload = {
            "sub": "user_abc123",
            "iss": "hemory-router",
            "aud": "hemory",
            "iat": int(time.time()),
            "exp": int(time.time()) + 3600,
            "jti": "test-jti"
        }
        
        token = jwt.encode(payload, test_rsa_keys["private_key"], algorithm="RS256")
        
        result = jwt_verifier.verify_token(token)
        
        assert result["sub"] == "user_abc123"
        assert result["iss"] == "hemory-router"
    
    def test_verify_expired_token(self, jwt_verifier, test_rsa_keys):
        """Test verifying an expired token raises error"""
        payload = {
            "sub": "user_abc123",
            "iss": "hemory-router",
            "aud": "hemory",
            "iat": int(time.time()) - 7200,
            "exp": int(time.time()) - 3600,
            "jti": "test-jti"
        }
        
        token = jwt.encode(payload, test_rsa_keys["private_key"], algorithm="RS256")
        
        with pytest.raises(jwt.ExpiredSignatureError):
            jwt_verifier.verify_token(token)
    
    def test_verify_wrong_issuer(self, jwt_verifier, test_rsa_keys):
        """Test verifying token with wrong issuer"""
        payload = {
            "sub": "user_abc123",
            "iss": "wrong-issuer",
            "aud": "hemory",
            "iat": int(time.time()),
            "exp": int(time.time()) + 3600,
            "jti": "test-jti"
        }
        
        token = jwt.encode(payload, test_rsa_keys["private_key"], algorithm="RS256")
        
        with pytest.raises(jwt.InvalidIssuerError):
            jwt_verifier.verify_token(token)
    
    def test_verify_wrong_audience(self, jwt_verifier, test_rsa_keys):
        """Test verifying token with wrong audience"""
        payload = {
            "sub": "user_abc123",
            "iss": "hemory-router",
            "aud": "wrong-audience",
            "iat": int(time.time()),
            "exp": int(time.time()) + 3600,
            "jti": "test-jti"
        }
        
        token = jwt.encode(payload, test_rsa_keys["private_key"], algorithm="RS256")
        
        with pytest.raises(jwt.InvalidAudienceError):
            jwt_verifier.verify_token(token)
    
    def test_verify_token_with_key_rotation(self, test_rsa_keys):
        """Test that verifier handles key rotation"""
        from cryptography.hazmat.primitives.asymmetric import rsa as rsa_module
        from cryptography.hazmat.backends import default_backend
        import base64
        
        jwks_valid = {"keys": [test_rsa_keys["jwk"]]}
        
        verifier = JWTVerifier("http://router:8033/api/v1/auth/.well-known/jwks.json")
        
        payload = {
            "sub": "user_abc123",
            "iss": "hemory-router",
            "aud": "hemory",
            "iat": int(time.time()),
            "exp": int(time.time()) + 3600,
            "jti": "test-jti"
        }
        
        token = jwt.encode(payload, test_rsa_keys["private_key"], algorithm="RS256")
        
        # Generate a stale (wrong) key
        stale_private_key = rsa_module.generate_private_key(
            public_exponent=65537,
            key_size=2048,
            backend=default_backend()
        )
        stale_public_key = stale_private_key.public_key()
        stale_numbers = stale_public_key.public_numbers()
        
        def int_to_base64url(n: int) -> str:
            byte_length = (n.bit_length() + 7) // 8
            n_bytes = n.to_bytes(byte_length, byteorder='big')
            return base64.urlsafe_b64encode(n_bytes).decode().rstrip('=')
        
        stale_jwk = {
            "kty": "RSA",
            "kid": "hemory-2024-01",
            "use": "sig",
            "alg": "RS256",
            "n": int_to_base64url(stale_numbers.n),
            "e": int_to_base64url(stale_numbers.e)
        }
        jwks_stale = {"keys": [stale_jwk]}
        
        # First call returns stale key, second returns correct key
        call_count = 0
        def mock_fetch():
            nonlocal call_count
            call_count += 1
            if call_count == 1:
                return jwks_stale
            return jwks_valid
        
        verifier._fetch_jwks = mock_fetch
        
        result = verifier.verify_token(token)
        
        assert result["sub"] == "user_abc123"
        assert call_count == 2


class TestVerifyJWTTokenMiddleware:
    """Tests for verify_jwt_token FastAPI dependency"""
    
    @pytest.mark.asyncio
    async def test_valid_bearer_token(self, jwt_verifier, test_rsa_keys):
        """Test that valid Bearer token returns user_id"""
        payload = {
            "sub": "user_abc123",
            "iss": "hemory-router",
            "aud": "hemory",
            "iat": int(time.time()),
            "exp": int(time.time()) + 3600,
            "jti": "test-jti"
        }
        
        token = jwt.encode(payload, test_rsa_keys["private_key"], algorithm="RS256")
        authorization = f"Bearer {token}"
        
        with patch("hemory_vault.shared.auth_middleware.get_jwt_verifier", return_value=jwt_verifier):
            result = await verify_jwt_token(authorization=authorization)
            
            assert result.user_id == "user_abc123"
            assert result.session_id is None
    
    @pytest.mark.asyncio
    async def test_missing_authorization_header(self):
        """Test that missing Authorization header raises 401"""
        with pytest.raises(HTTPException) as exc_info:
            await verify_jwt_token(authorization=None)
        
        assert exc_info.value.status_code == 401
        assert exc_info.value.detail["error"] == "MISSING_TOKEN"
    
    @pytest.mark.asyncio
    async def test_invalid_authorization_format(self):
        """Test that non-Bearer authorization raises 401"""
        with pytest.raises(HTTPException) as exc_info:
            await verify_jwt_token(authorization="Basic dXNlcjpwYXNz")
        
        assert exc_info.value.status_code == 401
        assert exc_info.value.detail["error"] == "INVALID_AUTH_HEADER"
    
    @pytest.mark.asyncio
    async def test_expired_token(self, jwt_verifier, test_rsa_keys):
        """Test that expired token raises 401"""
        payload = {
            "sub": "user_abc123",
            "iss": "hemory-router",
            "aud": "hemory",
            "iat": int(time.time()) - 7200,
            "exp": int(time.time()) - 3600,
            "jti": "test-jti"
        }
        
        token = jwt.encode(payload, test_rsa_keys["private_key"], algorithm="RS256")
        
        with patch("hemory_vault.shared.auth_middleware.get_jwt_verifier", return_value=jwt_verifier):
            with pytest.raises(HTTPException) as exc_info:
                await verify_jwt_token(authorization=f"Bearer {token}")
            
            assert exc_info.value.status_code == 401
            assert exc_info.value.detail["error"] == "TOKEN_EXPIRED"
    
    @pytest.mark.asyncio
    async def test_invalid_token(self, jwt_verifier):
        """Test that invalid token raises 401"""
        with patch("hemory_vault.shared.auth_middleware.get_jwt_verifier", return_value=jwt_verifier):
            with pytest.raises(HTTPException) as exc_info:
                await verify_jwt_token(authorization="Bearer invalid.token.here")
            
            assert exc_info.value.status_code == 401
            assert exc_info.value.detail["error"] == "INVALID_TOKEN"
    
    @pytest.mark.asyncio
    async def test_token_missing_sub_claim(self, jwt_verifier, test_rsa_keys):
        """Test that token without 'sub' claim raises 401"""
        payload = {
            "iss": "hemory-router",
            "aud": "hemory",
            "iat": int(time.time()),
            "exp": int(time.time()) + 3600,
            "jti": "test-jti"
        }
        
        token = jwt.encode(payload, test_rsa_keys["private_key"], algorithm="RS256")
        
        with patch("hemory_vault.shared.auth_middleware.get_jwt_verifier", return_value=jwt_verifier):
            with pytest.raises(HTTPException) as exc_info:
                await verify_jwt_token(authorization=f"Bearer {token}")
            
            assert exc_info.value.status_code == 401
            assert exc_info.value.detail["error"] == "INVALID_TOKEN"
    
    @pytest.mark.asyncio
    async def test_verifier_not_initialized(self):
        """Test that uninitialized verifier raises 500"""
        with patch("hemory_vault.shared.auth_middleware.get_jwt_verifier", side_effect=RuntimeError("Not initialized")):
            with pytest.raises(HTTPException) as exc_info:
                await verify_jwt_token(authorization="Bearer some.token.here")
            
            assert exc_info.value.status_code == 500
            assert exc_info.value.detail["error"] == "AUTH_CONFIG_ERROR"


class TestJWTVerifierSingleton:
    """Tests for JWT verifier singleton management"""
    
    def test_init_jwt_verifier(self):
        """Test initializing JWT verifier"""
        init_jwt_verifier("http://router:8033/api/v1/auth/.well-known/jwks.json")
        
        verifier = get_jwt_verifier()
        assert verifier is not None
        assert isinstance(verifier, JWTVerifier)
    
    def test_get_jwt_verifier_not_initialized(self):
        """Test getting verifier before initialization raises error"""
        # Reset singleton
        import hemory_vault.shared.jwt_verifier as jwt_verifier_module
        jwt_verifier_module._verifier = None
        
        with pytest.raises(RuntimeError, match="JWT verifier not initialized"):
            get_jwt_verifier()
