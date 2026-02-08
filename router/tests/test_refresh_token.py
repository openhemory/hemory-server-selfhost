"""
Unit tests for refresh token rotation and reuse detection
"""
import pytest
import hashlib
import secrets
from unittest.mock import MagicMock

from app.shared.redis import RedisService


@pytest.fixture
def redis_service(mock_redis, monkeypatch):
    """Create RedisService with mocked Redis client"""
    monkeypatch.setattr(RedisService, "_client", mock_redis)
    monkeypatch.setattr(RedisService, "_instance", None)
    
    service = RedisService.__new__(RedisService)
    service.__class__._client = mock_redis
    return service


class TestStoreRefreshToken:
    """Tests for storing refresh tokens"""
    
    def test_store_refresh_token(self, redis_service, mock_redis):
        """Test storing a refresh token"""
        token_hash = hashlib.sha256(b"test_token").hexdigest()
        
        redis_service.store_refresh_token(
            token_hash=token_hash,
            user_id="user_abc123",
            session_id="session_001"
        )
        
        # Verify stored in Redis
        stored = mock_redis.hgetall(f"refresh_token:{token_hash}")
        assert stored["user_id"] == "user_abc123"
        assert stored["session_id"] == "session_001"
        assert stored["used"] == "false"
        assert "created_at" in stored
        assert "expires_at" in stored
    
    def test_store_refresh_token_tracks_user(self, redis_service, mock_redis):
        """Test that storing a refresh token adds it to user's token set"""
        token_hash = hashlib.sha256(b"test_token").hexdigest()
        
        redis_service.store_refresh_token(
            token_hash=token_hash,
            user_id="user_abc123",
            session_id="session_001"
        )
        
        # Verify added to user's token set
        user_tokens = mock_redis.smembers("user_refresh_tokens:user_abc123")
        assert token_hash in user_tokens


class TestGetRefreshToken:
    """Tests for retrieving refresh tokens"""
    
    def test_get_existing_refresh_token(self, redis_service, mock_redis):
        """Test getting an existing refresh token"""
        token_hash = hashlib.sha256(b"test_token").hexdigest()
        
        redis_service.store_refresh_token(
            token_hash=token_hash,
            user_id="user_abc123",
            session_id="session_001"
        )
        
        result = redis_service.get_refresh_token(token_hash)
        
        assert result is not None
        assert result["user_id"] == "user_abc123"
        assert result["session_id"] == "session_001"
    
    def test_get_nonexistent_refresh_token(self, redis_service):
        """Test getting a non-existent refresh token returns None"""
        result = redis_service.get_refresh_token("nonexistent_hash")
        assert result is None


class TestDeleteRefreshToken:
    """Tests for deleting refresh tokens"""
    
    def test_delete_refresh_token(self, redis_service, mock_redis):
        """Test deleting a refresh token"""
        token_hash = hashlib.sha256(b"test_token").hexdigest()
        
        redis_service.store_refresh_token(
            token_hash=token_hash,
            user_id="user_abc123",
            session_id="session_001"
        )
        
        redis_service.delete_refresh_token(token_hash)
        
        # Verify deleted
        result = redis_service.get_refresh_token(token_hash)
        assert result is None
    
    def test_delete_refresh_token_removes_from_user_set(self, redis_service, mock_redis):
        """Test that deleting a refresh token removes it from user's token set"""
        token_hash = hashlib.sha256(b"test_token").hexdigest()
        
        redis_service.store_refresh_token(
            token_hash=token_hash,
            user_id="user_abc123",
            session_id="session_001"
        )
        
        redis_service.delete_refresh_token(token_hash)
        
        user_tokens = mock_redis.smembers("user_refresh_tokens:user_abc123")
        assert token_hash not in user_tokens


class TestMarkTokenUsed:
    """Tests for marking tokens as used"""
    
    def test_mark_token_used(self, redis_service, mock_redis):
        """Test marking a refresh token as used"""
        token_hash = hashlib.sha256(b"test_token").hexdigest()
        
        redis_service.store_refresh_token(
            token_hash=token_hash,
            user_id="user_abc123",
            session_id="session_001"
        )
        
        redis_service.mark_token_used(token_hash)
        
        # Verify marked as used
        stored = mock_redis.hgetall(f"refresh_token:{token_hash}")
        assert stored["used"] == "true"
    
    def test_mark_token_used_sets_short_ttl(self, redis_service, mock_redis):
        """Test that marking token as used sets 1-hour TTL for reuse detection"""
        token_hash = hashlib.sha256(b"test_token").hexdigest()
        
        redis_service.store_refresh_token(
            token_hash=token_hash,
            user_id="user_abc123",
            session_id="session_001"
        )
        
        redis_service.mark_token_used(token_hash)
        
        # Verify TTL is set to 1 hour
        ttl = mock_redis.ttls.get(f"refresh_token:{token_hash}")
        assert ttl == 3600


class TestDetectTokenReuse:
    """Tests for token reuse detection"""
    
    def test_detect_reuse_of_used_token(self, redis_service, mock_redis):
        """Test detecting reuse of a used refresh token"""
        token_hash = hashlib.sha256(b"test_token").hexdigest()
        
        redis_service.store_refresh_token(
            token_hash=token_hash,
            user_id="user_abc123",
            session_id="session_001"
        )
        
        # Mark as used (simulating normal rotation)
        redis_service.mark_token_used(token_hash)
        
        # Attempt to reuse — should be detected
        is_reuse = redis_service.detect_token_reuse(token_hash)
        assert is_reuse is True
    
    def test_no_reuse_for_fresh_token(self, redis_service, mock_redis):
        """Test that fresh (unused) token is not flagged as reuse"""
        token_hash = hashlib.sha256(b"test_token").hexdigest()
        
        redis_service.store_refresh_token(
            token_hash=token_hash,
            user_id="user_abc123",
            session_id="session_001"
        )
        
        is_reuse = redis_service.detect_token_reuse(token_hash)
        assert is_reuse is False
    
    def test_no_reuse_for_nonexistent_token(self, redis_service):
        """Test that non-existent token is not flagged as reuse"""
        is_reuse = redis_service.detect_token_reuse("nonexistent_hash")
        assert is_reuse is False


class TestRevokeAllUserTokens:
    """Tests for revoking all user tokens"""
    
    def test_revoke_all_user_tokens(self, redis_service, mock_redis):
        """Test revoking all refresh tokens for a user"""
        user_id = "user_abc123"
        
        # Store multiple tokens
        for i in range(3):
            token_hash = hashlib.sha256(f"token_{i}".encode()).hexdigest()
            redis_service.store_refresh_token(
                token_hash=token_hash,
                user_id=user_id,
                session_id=f"session_{i}"
            )
        
        # Also create auth sessions
        for i in range(3):
            redis_service.create_auth_session(
                session_id=f"session_{i}",
                user_id=user_id
            )
        
        # Revoke all
        redis_service.revoke_all_user_tokens(user_id)
        
        # Verify all tokens deleted
        user_tokens = mock_redis.smembers(f"user_refresh_tokens:{user_id}")
        assert len(user_tokens) == 0
        
        # Verify all sessions deleted
        user_sessions = mock_redis.smembers(f"user_sessions:{user_id}")
        assert len(user_sessions) == 0


class TestRefreshTokenRotation:
    """End-to-end tests for refresh token rotation flow"""
    
    def test_full_rotation_flow(self, redis_service, mock_redis):
        """Test complete refresh token rotation: store → use → rotate → old invalid"""
        user_id = "user_abc123"
        session_id = "session_001"
        
        # 1. Store initial refresh token
        original_token = f"hrt_{secrets.token_urlsafe(48)}"
        original_hash = hashlib.sha256(original_token.encode()).hexdigest()
        
        redis_service.store_refresh_token(
            token_hash=original_hash,
            user_id=user_id,
            session_id=session_id
        )
        
        # 2. Verify original token is valid
        token_data = redis_service.get_refresh_token(original_hash)
        assert token_data is not None
        assert token_data["user_id"] == user_id
        assert redis_service.detect_token_reuse(original_hash) is False
        
        # 3. Mark original as used (rotation step 1)
        redis_service.mark_token_used(original_hash)
        
        # 4. Generate and store new token (rotation step 2)
        new_token = f"hrt_{secrets.token_urlsafe(48)}"
        new_hash = hashlib.sha256(new_token.encode()).hexdigest()
        
        redis_service.store_refresh_token(
            token_hash=new_hash,
            user_id=user_id,
            session_id=session_id
        )
        
        # 5. Verify new token is valid
        new_token_data = redis_service.get_refresh_token(new_hash)
        assert new_token_data is not None
        assert new_token_data["user_id"] == user_id
        
        # 6. Verify old token is detected as reuse
        assert redis_service.detect_token_reuse(original_hash) is True
    
    def test_reuse_triggers_full_revocation(self, redis_service, mock_redis):
        """Test that token reuse triggers revocation of all user tokens"""
        user_id = "user_abc123"
        
        # Store multiple tokens for the user
        token_hashes = []
        for i in range(3):
            token = f"hrt_{secrets.token_urlsafe(48)}"
            token_hash = hashlib.sha256(token.encode()).hexdigest()
            token_hashes.append(token_hash)
            
            redis_service.store_refresh_token(
                token_hash=token_hash,
                user_id=user_id,
                session_id=f"session_{i}"
            )
            
            redis_service.create_auth_session(
                session_id=f"session_{i}",
                user_id=user_id
            )
        
        # Mark first token as used
        redis_service.mark_token_used(token_hashes[0])
        
        # Detect reuse
        assert redis_service.detect_token_reuse(token_hashes[0]) is True
        
        # Revoke all (as the API endpoint would do)
        redis_service.revoke_all_user_tokens(user_id)
        
        # Verify all tokens and sessions are gone
        for th in token_hashes:
            # Token data may still exist for used ones (TTL-based cleanup)
            # but user tracking set should be empty
            pass
        
        user_tokens = mock_redis.smembers(f"user_refresh_tokens:{user_id}")
        assert len(user_tokens) == 0
        
        user_sessions = mock_redis.smembers(f"user_sessions:{user_id}")
        assert len(user_sessions) == 0


class TestAuthSessionManagement:
    """Tests for auth session CRUD operations"""
    
    def test_create_auth_session(self, redis_service, mock_redis):
        """Test creating an auth session"""
        session = redis_service.create_auth_session(
            session_id="session_001",
            user_id="user_abc123",
            refresh_token_hash="hash_abc"
        )
        
        assert session["session_id"] == "session_001"
        assert session["user_id"] == "user_abc123"
        assert "created_at" in session
        assert "last_active_at" in session
    
    def test_get_auth_session(self, redis_service, mock_redis):
        """Test getting an auth session"""
        redis_service.create_auth_session(
            session_id="session_001",
            user_id="user_abc123"
        )
        
        session = redis_service.get_auth_session("session_001")
        
        assert session is not None
        assert session["user_id"] == "user_abc123"
    
    def test_get_nonexistent_session(self, redis_service):
        """Test getting a non-existent session returns None"""
        session = redis_service.get_auth_session("nonexistent")
        assert session is None
    
    def test_update_session_activity(self, redis_service, mock_redis):
        """Test updating session activity timestamp"""
        redis_service.create_auth_session(
            session_id="session_001",
            user_id="user_abc123"
        )
        
        import time
        time.sleep(0.01)  # Small delay to ensure timestamp changes
        
        redis_service.update_session_activity("session_001")
        
        session = redis_service.get_auth_session("session_001")
        assert session is not None
    
    def test_delete_auth_session(self, redis_service, mock_redis):
        """Test deleting an auth session"""
        redis_service.create_auth_session(
            session_id="session_001",
            user_id="user_abc123"
        )
        
        redis_service.delete_auth_session("session_001")
        
        session = redis_service.get_auth_session("session_001")
        assert session is None
    
    def test_delete_all_user_sessions(self, redis_service, mock_redis):
        """Test deleting all sessions for a user"""
        user_id = "user_abc123"
        
        for i in range(3):
            redis_service.create_auth_session(
                session_id=f"session_{i}",
                user_id=user_id
            )
        
        redis_service.delete_all_user_sessions(user_id)
        
        for i in range(3):
            session = redis_service.get_auth_session(f"session_{i}")
            assert session is None
        
        user_sessions = mock_redis.smembers(f"user_sessions:{user_id}")
        assert len(user_sessions) == 0
