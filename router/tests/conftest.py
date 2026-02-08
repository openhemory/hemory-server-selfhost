"""
Pytest fixtures for router tests
"""
import pytest
import os
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.backends import default_backend


@pytest.fixture(scope="session")
def test_rsa_keys():
    """Generate RSA key pair for testing"""
    private_key = rsa.generate_private_key(
        public_exponent=65537,
        key_size=2048,
        backend=default_backend()
    )
    
    private_pem = private_key.private_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=serialization.NoEncryption()
    ).decode()
    
    public_key = private_key.public_key()
    public_pem = public_key.public_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PublicFormat.SubjectPublicKeyInfo
    ).decode()
    
    return {
        "private_key": private_pem,
        "public_key": public_pem
    }


@pytest.fixture(scope="session", autouse=True)
def setup_test_env(test_rsa_keys):
    """Setup test environment variables"""
    os.environ["JWT_PRIVATE_KEY"] = test_rsa_keys["private_key"]
    os.environ["JWT_PUBLIC_KEY"] = test_rsa_keys["public_key"]
    os.environ["APPLE_BUNDLE_ID"] = "com.hemory.test"
    os.environ["APPLE_PASS_THROUGH"] = "true"
    os.environ["AUTH_WHITELIST_ENABLED"] = "false"
    os.environ["REDIS_HOST"] = "localhost"
    os.environ["REDIS_PORT"] = "6379"
    os.environ["REDIS_DB"] = "1"  # Use separate DB for tests
    
    yield
    
    # Cleanup
    for key in ["JWT_PRIVATE_KEY", "JWT_PUBLIC_KEY", "APPLE_BUNDLE_ID", 
                "APPLE_PASS_THROUGH", "AUTH_WHITELIST_ENABLED"]:
        os.environ.pop(key, None)


@pytest.fixture
def mock_redis(monkeypatch):
    """Mock Redis client for tests that don't need real Redis"""
    class MockRedis:
        def __init__(self):
            self.data = {}
            self.sets = {}
            self.ttls = {}
        
        def hset(self, key, field=None, value=None, mapping=None, **kwargs):
            # Support both hset(key, field, value) and hset(key, mapping={...})
            if mapping:
                self.data.setdefault(key, {}).update(mapping)
            elif field is not None and value is not None:
                self.data.setdefault(key, {})[field] = value
            if kwargs:
                self.data.setdefault(key, {}).update(kwargs)
        
        def hgetall(self, key):
            return self.data.get(key, {})
        
        def get(self, key):
            return self.data.get(key)
        
        def set(self, key, value, ex=None):
            self.data[key] = value
            if ex:
                self.ttls[key] = ex
        
        def delete(self, *keys):
            for key in keys:
                self.data.pop(key, None)
                self.ttls.pop(key, None)
                self.sets.pop(key, None)
        
        def exists(self, key):
            return key in self.data
        
        def expire(self, key, seconds):
            self.ttls[key] = seconds
        
        def sadd(self, key, *values):
            self.sets.setdefault(key, set()).update(values)
        
        def smembers(self, key):
            return self.sets.get(key, set()).copy()
        
        def srem(self, key, *values):
            if key in self.sets:
                self.sets[key].difference_update(values)
        
        def eval(self, script, num_keys, *keys_and_args):
            """Mock Redis Lua script evaluation for atomic_check_and_mark_token_used"""
            # Extract the key from arguments
            key = keys_and_args[0] if keys_and_args else None
            if not key:
                return -1
            
            # Check if key exists
            if key not in self.data:
                return -1
            
            # Check if already used
            token_data = self.data.get(key, {})
            if token_data.get("used") == "true":
                return 1
            
            # Mark as used and set TTL
            self.data[key]["used"] = "true"
            self.ttls[key] = 3600
            return 0
    
    return MockRedis()
