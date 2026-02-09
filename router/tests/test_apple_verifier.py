"""
Unit tests for Apple Identity Token verification
"""
import pytest
import jwt
import json
import time
from unittest.mock import AsyncMock, patch, MagicMock

from app.auth.apple_verifier import AppleVerifier, get_apple_verifier, AppleServiceError


@pytest.fixture
def apple_verifier(mock_redis, monkeypatch):
    """Create AppleVerifier instance with mocked Redis"""
    from app.shared.redis import RedisService
    
    # Mock RedisService to use mock_redis
    monkeypatch.setattr(RedisService, "_client", mock_redis)
    
    verifier = AppleVerifier()
    return verifier


@pytest.fixture
def apple_rsa_keys():
    """Generate Apple RSA key pair for testing"""
    from cryptography.hazmat.primitives.asymmetric import rsa
    from cryptography.hazmat.primitives import serialization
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
        "kid": "test-apple-key",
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


@pytest.mark.asyncio
async def test_get_apple_public_keys_from_cache(apple_verifier, mock_redis):
    """Test fetching Apple JWKS from cache"""
    # Setup cached JWKS
    cached_jwks = {"keys": [{"kid": "test", "kty": "RSA"}]}
    mock_redis.set("auth:apple_jwks", json.dumps(cached_jwks))
    
    # Fetch keys
    jwks = await apple_verifier.get_apple_public_keys()
    
    assert jwks == cached_jwks


@pytest.mark.asyncio
async def test_get_apple_public_keys_from_server(apple_verifier, mock_redis, apple_rsa_keys):
    """Test fetching Apple JWKS from Apple servers"""
    jwks_response = {"keys": [apple_rsa_keys["jwk"]]}
    
    mock_response = MagicMock()
    mock_response.json.return_value = jwks_response
    mock_response.raise_for_status = MagicMock()
    
    mock_client_instance = AsyncMock()
    mock_client_instance.get.return_value = mock_response
    
    with patch("httpx.AsyncClient") as mock_client:
        mock_client.return_value.__aenter__.return_value = mock_client_instance
        
        jwks = await apple_verifier.get_apple_public_keys(force_refresh=True)
        
        assert jwks == jwks_response
        # Verify cached
        cached = mock_redis.get("auth:apple_jwks")
        assert json.loads(cached) == jwks_response


@pytest.mark.asyncio
async def test_verify_identity_token_pass_through_mode(apple_verifier, apple_rsa_keys):
    """Test identity token verification in pass-through mode (APPLE_PASS_THROUGH=true)"""
    # Create a test identity token
    payload = {
        "sub": "001234.test.apple.user",
        "email": "test@privaterelay.appleid.com",
        "iss": "https://appleid.apple.com",
        "aud": "com.hemory.test",
        "exp": int(time.time()) + 3600,
        "iat": int(time.time())
    }
    
    token = jwt.encode(payload, "fake-key", algorithm="HS256")
    
    # Verify in pass-through mode (signature not checked)
    result = await apple_verifier.verify_identity_token(token)
    
    assert result["sub"] == "001234.test.apple.user"
    assert result["email"] == "test@privaterelay.appleid.com"


@pytest.mark.asyncio
async def test_verify_identity_token_production_mode(apple_verifier, apple_rsa_keys, monkeypatch):
    """Test identity token verification in production mode"""
    # Disable pass-through
    monkeypatch.setattr(apple_verifier.config, "apple_pass_through", False)
    monkeypatch.setattr(apple_verifier.config, "apple_bundle_id", "com.hemory.test")
    
    # Create a valid identity token signed with Apple's key
    payload = {
        "sub": "001234.test.apple.user",
        "email": "test@privaterelay.appleid.com",
        "iss": "https://appleid.apple.com",
        "aud": "com.hemory.test",
        "exp": int(time.time()) + 3600,
        "iat": int(time.time())
    }
    
    token = jwt.encode(
        payload,
        apple_rsa_keys["private_key"],
        algorithm="RS256",
        headers={"kid": "test-apple-key"}
    )
    
    # Mock get_apple_public_keys to return our test JWKS
    jwks = {"keys": [apple_rsa_keys["jwk"]]}
    
    with patch.object(apple_verifier, "get_apple_public_keys", return_value=jwks):
        result = await apple_verifier.verify_identity_token(token)
        
        assert result["sub"] == "001234.test.apple.user"
        assert result["email"] == "test@privaterelay.appleid.com"


@pytest.mark.asyncio
async def test_verify_identity_token_expired(apple_verifier, apple_rsa_keys, monkeypatch):
    """Test identity token verification with expired token"""
    monkeypatch.setattr(apple_verifier.config, "apple_pass_through", False)
    monkeypatch.setattr(apple_verifier.config, "apple_bundle_id", "com.hemory.test")
    
    # Create expired token
    payload = {
        "sub": "001234.test.apple.user",
        "iss": "https://appleid.apple.com",
        "aud": "com.hemory.test",
        "exp": int(time.time()) - 3600,  # Expired 1 hour ago
        "iat": int(time.time()) - 7200
    }
    
    token = jwt.encode(
        payload,
        apple_rsa_keys["private_key"],
        algorithm="RS256",
        headers={"kid": "test-apple-key"}
    )
    
    jwks = {"keys": [apple_rsa_keys["jwk"]]}
    
    with patch.object(apple_verifier, "get_apple_public_keys", return_value=jwks):
        with pytest.raises(ValueError, match="Identity token expired"):
            await apple_verifier.verify_identity_token(token)


@pytest.mark.asyncio
async def test_verify_identity_token_wrong_audience(apple_verifier, apple_rsa_keys, monkeypatch):
    """Test identity token verification with wrong audience"""
    monkeypatch.setattr(apple_verifier.config, "apple_pass_through", False)
    monkeypatch.setattr(apple_verifier.config, "apple_bundle_id", "com.hemory.test")
    
    # Create token with wrong audience
    payload = {
        "sub": "001234.test.apple.user",
        "iss": "https://appleid.apple.com",
        "aud": "com.wrong.app",  # Wrong audience
        "exp": int(time.time()) + 3600,
        "iat": int(time.time())
    }
    
    token = jwt.encode(
        payload,
        apple_rsa_keys["private_key"],
        algorithm="RS256",
        headers={"kid": "test-apple-key"}
    )
    
    jwks = {"keys": [apple_rsa_keys["jwk"]]}
    
    with patch.object(apple_verifier, "get_apple_public_keys", return_value=jwks):
        with pytest.raises(ValueError, match="audience mismatch"):
            await apple_verifier.verify_identity_token(token)


@pytest.mark.asyncio
async def test_verify_identity_token_key_rotation(apple_verifier, apple_rsa_keys, monkeypatch):
    """Test identity token verification handles Apple key rotation (retry on InvalidTokenError)"""
    from cryptography.hazmat.primitives.asymmetric import rsa as rsa_module
    from cryptography.hazmat.backends import default_backend
    import base64
    
    monkeypatch.setattr(apple_verifier.config, "apple_pass_through", False)
    monkeypatch.setattr(apple_verifier.config, "apple_bundle_id", "com.hemory.test")
    
    payload = {
        "sub": "001234.test.apple.user",
        "iss": "https://appleid.apple.com",
        "aud": "com.hemory.test",
        "exp": int(time.time()) + 3600,
        "iat": int(time.time())
    }
    
    token = jwt.encode(
        payload,
        apple_rsa_keys["private_key"],
        algorithm="RS256",
        headers={"kid": "test-apple-key"}
    )
    
    # Generate a DIFFERENT (stale) key to simulate cached stale key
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
        "kid": "test-apple-key",  # Same kid, different key
        "use": "sig",
        "alg": "RS256",
        "n": int_to_base64url(stale_numbers.n),
        "e": int_to_base64url(stale_numbers.e)
    }
    
    # First call returns stale JWKS (wrong key), second returns correct JWKS
    jwks_stale = {"keys": [stale_jwk]}
    jwks_valid = {"keys": [apple_rsa_keys["jwk"]]}
    
    call_count = 0
    async def mock_get_keys(force_refresh=False):
        nonlocal call_count
        call_count += 1
        if not force_refresh:
            return jwks_stale
        return jwks_valid
    
    with patch.object(apple_verifier, "get_apple_public_keys", side_effect=mock_get_keys):
        result = await apple_verifier.verify_identity_token(token)
        
        assert result["sub"] == "001234.test.apple.user"
        assert call_count == 2  # Called twice: initial (stale) + retry with refresh


@pytest.mark.asyncio
async def test_verify_identity_token_multiple_bundle_ids(apple_verifier, apple_rsa_keys, monkeypatch):
    """Test identity token verification with multiple allowed Bundle IDs"""
    monkeypatch.setattr(apple_verifier.config, "apple_pass_through", False)
    monkeypatch.setattr(apple_verifier.config, "apple_bundle_id", "com.hemory.app,com.hemory.app.watch")
    
    # Create token with Watch App bundle ID (second in list)
    payload = {
        "sub": "001234.test.apple.user",
        "iss": "https://appleid.apple.com",
        "aud": "com.hemory.app.watch",
        "exp": int(time.time()) + 3600,
        "iat": int(time.time())
    }
    
    token = jwt.encode(
        payload,
        apple_rsa_keys["private_key"],
        algorithm="RS256",
        headers={"kid": "test-apple-key"}
    )
    
    jwks = {"keys": [apple_rsa_keys["jwk"]]}
    
    with patch.object(apple_verifier, "get_apple_public_keys", return_value=jwks):
        result = await apple_verifier.verify_identity_token(token)
        
        assert result["sub"] == "001234.test.apple.user"
        assert result["aud"] == "com.hemory.app.watch"


@pytest.mark.asyncio
async def test_verify_identity_token_multiple_bundle_ids_with_whitespace(apple_verifier, apple_rsa_keys, monkeypatch):
    """Test identity token verification with whitespace in Bundle ID list"""
    monkeypatch.setattr(apple_verifier.config, "apple_pass_through", False)
    monkeypatch.setattr(apple_verifier.config, "apple_bundle_id", " com.hemory.app , com.hemory.app.watch ")
    
    # Create token with iOS bundle ID (first in list, with whitespace)
    payload = {
        "sub": "001234.test.apple.user",
        "iss": "https://appleid.apple.com",
        "aud": "com.hemory.app",
        "exp": int(time.time()) + 3600,
        "iat": int(time.time())
    }
    
    token = jwt.encode(
        payload,
        apple_rsa_keys["private_key"],
        algorithm="RS256",
        headers={"kid": "test-apple-key"}
    )
    
    jwks = {"keys": [apple_rsa_keys["jwk"]]}
    
    with patch.object(apple_verifier, "get_apple_public_keys", return_value=jwks):
        result = await apple_verifier.verify_identity_token(token)
        
        assert result["sub"] == "001234.test.apple.user"
        assert result["aud"] == "com.hemory.app"


@pytest.mark.asyncio
async def test_verify_identity_token_empty_bundle_id_config(apple_verifier, apple_rsa_keys, monkeypatch):
    """Test identity token verification with empty Bundle ID configuration raises RuntimeError (not ValueError)"""
    monkeypatch.setattr(apple_verifier.config, "apple_pass_through", False)
    monkeypatch.setattr(apple_verifier.config, "apple_bundle_id", "")
    
    payload = {
        "sub": "001234.test.apple.user",
        "iss": "https://appleid.apple.com",
        "aud": "com.hemory.app",
        "exp": int(time.time()) + 3600,
        "iat": int(time.time())
    }
    
    token = jwt.encode(
        payload,
        apple_rsa_keys["private_key"],
        algorithm="RS256",
        headers={"kid": "test-apple-key"}
    )
    
    jwks = {"keys": [apple_rsa_keys["jwk"]]}
    
    with patch.object(apple_verifier, "get_apple_public_keys", return_value=jwks):
        with pytest.raises(RuntimeError, match="Server configuration error"):
            await apple_verifier.verify_identity_token(token)


@pytest.mark.asyncio
async def test_get_apple_public_keys_network_failure(apple_verifier, mock_redis):
    """Test that JWKS fetch failure raises AppleServiceError, not ValueError"""
    # Simulate network timeout
    mock_client_instance = AsyncMock()
    mock_client_instance.get.side_effect = Exception("Connection timeout")
    
    with patch("httpx.AsyncClient") as mock_client:
        mock_client.return_value.__aenter__.return_value = mock_client_instance
        
        with pytest.raises(AppleServiceError, match="Failed to fetch Apple JWKS"):
            await apple_verifier.get_apple_public_keys(force_refresh=True)


@pytest.mark.asyncio
async def test_verify_identity_token_jwks_fetch_failure(apple_verifier, apple_rsa_keys, monkeypatch):
    """Test that JWKS fetch failure during verification raises AppleServiceError"""
    monkeypatch.setattr(apple_verifier.config, "apple_pass_through", False)
    monkeypatch.setattr(apple_verifier.config, "apple_bundle_id", "com.hemory.test")
    
    payload = {
        "sub": "001234.test.apple.user",
        "iss": "https://appleid.apple.com",
        "aud": "com.hemory.test",
        "exp": int(time.time()) + 3600,
        "iat": int(time.time())
    }
    
    token = jwt.encode(
        payload,
        apple_rsa_keys["private_key"],
        algorithm="RS256",
        headers={"kid": "test-apple-key"}
    )
    
    # Mock get_apple_public_keys to raise AppleServiceError
    with patch.object(apple_verifier, "get_apple_public_keys", side_effect=AppleServiceError("Network timeout")):
        with pytest.raises(AppleServiceError, match="Network timeout"):
            await apple_verifier.verify_identity_token(token)


@pytest.mark.asyncio
async def test_verify_identity_token_config_error_in_retry_path(apple_verifier, apple_rsa_keys, monkeypatch):
    """Test that config error in retry path raises RuntimeError, not wrapped as ValueError"""
    from cryptography.hazmat.primitives.asymmetric import rsa as rsa_module
    from cryptography.hazmat.backends import default_backend
    import base64
    
    monkeypatch.setattr(apple_verifier.config, "apple_pass_through", False)
    monkeypatch.setattr(apple_verifier.config, "apple_bundle_id", "com.hemory.test")
    
    payload = {
        "sub": "001234.test.apple.user",
        "iss": "https://appleid.apple.com",
        "aud": "com.hemory.test",
        "exp": int(time.time()) + 3600,
        "iat": int(time.time())
    }
    
    token = jwt.encode(
        payload,
        apple_rsa_keys["private_key"],
        algorithm="RS256",
        headers={"kid": "test-apple-key"}
    )
    
    # Generate stale key to trigger retry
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
        "kid": "test-apple-key",
        "use": "sig",
        "alg": "RS256",
        "n": int_to_base64url(stale_numbers.n),
        "e": int_to_base64url(stale_numbers.e)
    }
    
    jwks_stale = {"keys": [stale_jwk]}
    
    call_count = 0
    async def mock_get_keys(force_refresh=False):
        nonlocal call_count
        call_count += 1
        if not force_refresh:
            return jwks_stale
        # On retry, simulate config error by setting empty bundle_id
        monkeypatch.setattr(apple_verifier.config, "apple_bundle_id", "")
        return jwks_stale  # Return stale again to trigger config read
    
    with patch.object(apple_verifier, "get_apple_public_keys", side_effect=mock_get_keys):
        with pytest.raises(RuntimeError, match="Server configuration error"):
            await apple_verifier.verify_identity_token(token)
