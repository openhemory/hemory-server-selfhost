"""
Unit tests for JWT signing and verification (jwt_utils.py)
"""
import pytest
import jwt
import time
from unittest.mock import patch, MagicMock

from app.shared.jwt_utils import generate_access_token, verify_access_token, get_jwks


class TestGenerateAccessToken:
    """Tests for JWT access token generation"""
    
    def test_generate_valid_token(self, test_rsa_keys):
        """Test generating a valid JWT access token"""
        token = generate_access_token("user_abc123", "session_001")
        
        assert token is not None
        assert isinstance(token, str)
        assert len(token) > 0
    
    def test_token_contains_correct_claims(self, test_rsa_keys):
        """Test that generated token contains correct claims"""
        user_id = "user_abc123"
        session_id = "session_001"
        token = generate_access_token(user_id, session_id)
        
        # Decode without verification to inspect claims
        payload = jwt.decode(token, options={"verify_signature": False})
        
        assert payload["sub"] == user_id
        assert payload["iss"] == "hemory-router"
        assert payload["aud"] == "hemory"
        assert payload["sid"] == session_id
        assert "iat" in payload
        assert "exp" in payload
        assert "jti" in payload
    
    def test_token_expiry_is_correct(self, test_rsa_keys):
        """Test that token expiry matches configured TTL"""
        token = generate_access_token("user_abc123", "session_001")
        payload = jwt.decode(token, options={"verify_signature": False})
        
        # Default TTL is 900 seconds (15 minutes)
        expected_ttl = 900
        actual_ttl = payload["exp"] - payload["iat"]
        
        assert actual_ttl == expected_ttl
    
    def test_token_jti_is_unique(self, test_rsa_keys):
        """Test that each token has a unique JTI"""
        token1 = generate_access_token("user_abc123", "session_001")
        token2 = generate_access_token("user_abc123", "session_001")
        
        payload1 = jwt.decode(token1, options={"verify_signature": False})
        payload2 = jwt.decode(token2, options={"verify_signature": False})
        
        assert payload1["jti"] != payload2["jti"]
    
    def test_generate_token_without_private_key_raises(self, monkeypatch):
        """Test that generating token without private key raises ValueError"""
        from app.shared import config as config_module
        
        mock_config = MagicMock()
        mock_config.jwt_private_key = ""
        monkeypatch.setattr(config_module, "_config", mock_config)
        
        with pytest.raises(ValueError, match="JWT_PRIVATE_KEY not configured"):
            generate_access_token("user_abc123", "session_001")
        
        # Restore
        monkeypatch.setattr(config_module, "_config", None)


class TestVerifyAccessToken:
    """Tests for JWT access token verification"""
    
    def test_verify_valid_token(self, test_rsa_keys):
        """Test verifying a valid JWT access token"""
        token = generate_access_token("user_abc123", "session_001")
        payload = verify_access_token(token)
        
        assert payload["sub"] == "user_abc123"
        assert payload["iss"] == "hemory-router"
        assert payload["aud"] == "hemory"
    
    def test_verify_expired_token_raises(self, test_rsa_keys):
        """Test that verifying an expired token raises ExpiredSignatureError"""
        from cryptography.hazmat.primitives import serialization
        from cryptography.hazmat.backends import default_backend
        from app.shared.config import get_config
        
        config = get_config()
        private_key = serialization.load_pem_private_key(
            config.jwt_private_key.encode(),
            password=None,
            backend=default_backend()
        )
        
        # Create expired token
        payload = {
            "sub": "user_abc123",
            "iss": "hemory-router",
            "aud": "hemory",
            "iat": int(time.time()) - 7200,
            "exp": int(time.time()) - 3600,  # Expired 1 hour ago
            "jti": "test-jti"
        }
        
        token = jwt.encode(payload, private_key, algorithm="RS256")
        
        with pytest.raises(jwt.ExpiredSignatureError):
            verify_access_token(token)
    
    def test_verify_wrong_issuer_raises(self, test_rsa_keys):
        """Test that verifying token with wrong issuer raises"""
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
        
        with pytest.raises(jwt.InvalidIssuerError):
            verify_access_token(token)
    
    def test_verify_wrong_audience_raises(self, test_rsa_keys):
        """Test that verifying token with wrong audience raises"""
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
        
        with pytest.raises(jwt.InvalidAudienceError):
            verify_access_token(token)
    
    def test_verify_tampered_token_raises(self, test_rsa_keys):
        """Test that verifying a tampered token raises"""
        token = generate_access_token("user_abc123", "session_001")
        
        # Tamper with the token
        tampered_token = token[:-5] + "XXXXX"
        
        with pytest.raises(jwt.InvalidTokenError):
            verify_access_token(tampered_token)
    
    def test_verify_token_signed_with_different_key_raises(self, test_rsa_keys):
        """Test that verifying token signed with different key raises"""
        from cryptography.hazmat.primitives.asymmetric import rsa
        from cryptography.hazmat.backends import default_backend
        
        # Generate a different key pair
        other_private_key = rsa.generate_private_key(
            public_exponent=65537,
            key_size=2048,
            backend=default_backend()
        )
        
        payload = {
            "sub": "user_abc123",
            "iss": "hemory-router",
            "aud": "hemory",
            "iat": int(time.time()),
            "exp": int(time.time()) + 3600,
            "jti": "test-jti"
        }
        
        token = jwt.encode(payload, other_private_key, algorithm="RS256")
        
        with pytest.raises(jwt.InvalidTokenError):
            verify_access_token(token)


class TestGetJWKS:
    """Tests for JWKS endpoint generation"""
    
    def test_jwks_format(self, test_rsa_keys):
        """Test that JWKS has correct format"""
        jwks = get_jwks()
        
        assert "keys" in jwks
        assert len(jwks["keys"]) == 1
        
        key = jwks["keys"][0]
        assert key["kty"] == "RSA"
        assert key["kid"] == "hemory-2024-01"
        assert key["use"] == "sig"
        assert key["alg"] == "RS256"
        assert "n" in key
        assert "e" in key
    
    def test_jwks_public_key_can_verify_token(self, test_rsa_keys):
        """Test that the JWKS public key can verify tokens"""
        import json
        from jwt.algorithms import RSAAlgorithm
        
        # Generate a token
        token = generate_access_token("user_abc123", "session_001")
        
        # Get JWKS
        jwks = get_jwks()
        key_data = jwks["keys"][0]
        
        # Convert JWK to public key
        public_key = RSAAlgorithm.from_jwk(json.dumps(key_data))
        
        # Verify token with JWKS public key
        payload = jwt.decode(
            token,
            public_key,
            algorithms=["RS256"],
            audience="hemory",
            issuer="hemory-router"
        )
        
        assert payload["sub"] == "user_abc123"
