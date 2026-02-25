"""
Tests for Vault Registry — registration API, Redis storage, query endpoints
"""
import pytest
from fastapi.testclient import TestClient
from unittest.mock import patch, MagicMock

from app.main import app
from app.shared.redis import RedisService


@pytest.fixture
def client():
    return TestClient(app)


@pytest.fixture
def mock_redis():
    with patch.object(RedisService, '_client', None):
        with patch('app.shared.redis.redis.Redis') as mock:
            mock_client = MagicMock()
            mock.return_value = mock_client
            redis_service = RedisService()
            yield redis_service, mock_client


# --- Registration API Tests ---

def test_register_vault_success(client, mock_redis):
    redis_service, mock_client = mock_redis
    
    payload = {
        "vaultId": "test-vault-123",
        "endpoints": [
            {"url": "https://vault.example.com:8443", "type": "tunnel"},
            {"url": "http://192.168.1.100:8300", "type": "lan"},
        ]
    }
    
    with patch('app.vault.api.config.service_token', 'test-token'):
        response = client.post(
            "/api/v1/vault/register",
            json=payload,
            headers={"X-Service-Token": "test-token"}
        )
    
    assert response.status_code == 201
    data = response.json()
    assert data["vaultId"] == "test-vault-123"
    assert data["message"] == "Vault registered"


def test_register_vault_adds_detected_endpoint(client, mock_redis):
    """Router should auto-add an endpoint based on the client's connection IP (skip loopback)."""
    redis_service, mock_client = mock_redis
    
    payload = {
        "vaultId": "test-vault-456",
        "endpoints": [
            {"url": "http://192.168.1.100:8300", "type": "lan"},
        ]
    }
    
    with patch('app.vault.api.config.service_token', ''), \
         patch('app.vault.api.config.vault_register_no_auth', True):
        response = client.post(
            "/api/v1/vault/register",
            json=payload,
        )
    
    assert response.status_code == 201
    # Verify store_vault_registry was called
    assert mock_client.hset.called
    call_args = mock_client.hset.call_args
    import json
    stored_endpoints = json.loads(call_args[1]["mapping"]["endpoints"])
    # Should have original endpoint
    urls = [ep["url"] for ep in stored_endpoints]
    assert "http://192.168.1.100:8300" in urls
    # TestClient connects from testserver (loopback), should NOT add loopback endpoint
    loopback_urls = [url for url in urls if "127.0.0.1" in url or "localhost" in url]
    assert len(loopback_urls) == 0


def test_register_vault_no_duplicate_detected_endpoint(client, mock_redis):
    """Vault provides endpoints as-is, Router stores them without modification."""
    redis_service, mock_client = mock_redis
    
    payload = {
        "vaultId": "test-vault-789",
        "endpoints": [
            {"url": "https://st-vault-789.hemory.net", "type": "tunnel"},
            {"url": "http://192.168.1.50:8300", "type": "lan"},
        ]
    }
    
    with patch('app.vault.api.config.service_token', ''), \
         patch('app.vault.api.config.vault_register_no_auth', True):
        response = client.post(
            "/api/v1/vault/register",
            json=payload,
        )
    
    assert response.status_code == 201
    assert mock_client.hset.called
    call_args = mock_client.hset.call_args
    import json
    stored_endpoints = json.loads(call_args[1]["mapping"]["endpoints"])
    # Should have exactly the endpoints Vault provided, no more
    assert len(stored_endpoints) == 2
    urls = [ep["url"] for ep in stored_endpoints]
    assert "https://st-vault-789.hemory.net" in urls
    assert "http://192.168.1.50:8300" in urls


def test_register_vault_missing_token(client):
    payload = {
        "vaultId": "test-vault-123",
        "endpoints": [{"url": "http://192.168.1.10:8300", "type": "lan"}]
    }
    
    with patch('app.vault.api.config.service_token', 'test-token'):
        response = client.post("/api/v1/vault/register", json=payload)
    
    assert response.status_code == 401
    assert response.json()["detail"]["error"] == "MISSING_SERVICE_TOKEN"


def test_register_vault_invalid_token(client):
    payload = {
        "vaultId": "test-vault-123",
        "endpoints": [{"url": "http://192.168.1.10:8300", "type": "lan"}]
    }
    
    with patch('app.vault.api.config.service_token', 'correct-token'):
        response = client.post(
            "/api/v1/vault/register",
            json=payload,
            headers={"X-Service-Token": "wrong-token"}
        )
    
    assert response.status_code == 403
    assert response.json()["detail"]["error"] == "INVALID_SERVICE_TOKEN"


def test_register_vault_no_auth_when_token_empty(client, mock_redis):
    """显式开启 VAULT_REGISTER_NO_AUTH=true 时允许注册（带警告）。"""
    redis_service, mock_client = mock_redis
    
    payload = {
        "vaultId": "test-vault-123",
        "endpoints": [{"url": "http://192.168.1.10:8300", "type": "lan"}]
    }
    
    with patch('app.vault.api.config.service_token', ''), \
         patch('app.vault.api.config.vault_register_no_auth', True):
        response = client.post("/api/v1/vault/register", json=payload)
    
    assert response.status_code == 201


def test_register_vault_fail_closed_when_token_empty_production(client):
    """SERVICE_TOKEN 为空且未开启 VAULT_REGISTER_NO_AUTH 时拒绝注册（fail-closed）。"""
    payload = {
        "vaultId": "test-vault-123",
        "endpoints": [{"url": "http://192.168.1.10:8300", "type": "lan"}]
    }
    
    with patch('app.vault.api.config.service_token', ''), \
         patch('app.vault.api.config.vault_register_no_auth', False):
        response = client.post("/api/v1/vault/register", json=payload)
    
    assert response.status_code == 503
    assert response.json()["detail"]["error"] == "SERVICE_TOKEN_NOT_CONFIGURED"


def test_register_vault_invalid_url(client):
    payload = {
        "vaultId": "test-vault-123",
        "endpoints": [{"url": "not-a-url", "type": "loopback"}]
    }
    
    with patch('app.vault.api.config.service_token', ''), \
         patch('app.vault.api.config.vault_register_no_auth', True):
        response = client.post("/api/v1/vault/register", json=payload)
    
    assert response.status_code == 422


def test_register_vault_empty_endpoints(client):
    payload = {
        "vaultId": "test-vault-123",
        "endpoints": []
    }
    
    with patch('app.vault.api.config.service_token', ''), \
         patch('app.vault.api.config.vault_register_no_auth', True):
        response = client.post("/api/v1/vault/register", json=payload)
    
    assert response.status_code == 422


# --- Redis Storage Tests ---

def test_redis_store_and_get_vault_registry():
    redis_service = RedisService()
    mock_client = MagicMock()
    
    endpoints = [
        {"url": "https://vault.example.com:8443", "type": "tunnel"},
        {"url": "http://192.168.1.100:8300", "type": "lan"},
    ]
    
    with patch.object(RedisService, '_client', mock_client):
        redis_service.store_vault_registry("vault-123", endpoints)
    
    # Verify hset was called
    assert mock_client.hset.called
    # Verify expire was called with TTL
    assert mock_client.expire.called
    call_args = mock_client.expire.call_args
    assert call_args[0][0] == "vault_registry:vault-123"
    assert call_args[0][1] == 300  # 5 minutes


def test_redis_get_vault_registry_not_found():
    redis_service = RedisService()
    mock_client = MagicMock()
    redis_service._client = mock_client
    mock_client.hgetall.return_value = {}
    
    result = redis_service.get_vault_registry("nonexistent")
    assert result is None


# --- Query Endpoint Tests ---

def test_get_vault_endpoint_no_registration(client):
    from app.shared.auth_middleware import verify_token
    app.dependency_overrides[verify_token] = lambda: "test-user"
    try:
        with patch('app.auth.api.config.default_vault_url', 'https://fallback.net'):
            with patch('app.vault.binding_service.BindingService.get_user_binding', return_value=None):
                response = client.get(
                    "/api/v1/auth/session/vault-endpoint",
                    headers={"Authorization": "Bearer fake-token"}
                )
    finally:
        app.dependency_overrides.pop(verify_token, None)
    
    assert response.status_code == 200
    data = response.json()
    assert data["vaultId"] is None
    assert data["endpoints"] == []
    assert data["fallbackUrl"] == "https://fallback.net"


def test_get_vault_endpoint_with_registration(client):
    from app.shared.auth_middleware import verify_token
    binding = {"vault_id": "vault-123", "source": "self_hosted", "bound_at": "2026-02-17T10:00:00Z"}
    registry = {
        "vault_id": "vault-123",
        "endpoints": [
            {"url": "https://vault.example.com:8443", "type": "tunnel"},
            {"url": "http://192.168.1.100:8300", "type": "lan"},
        ],
        "registered_at": "2026-02-17T10:00:00Z",
    }
    
    app.dependency_overrides[verify_token] = lambda: "test-user"
    try:
        with patch('app.auth.api.config.default_vault_url', 'https://fallback.net'):
            with patch('app.vault.binding_service.BindingService.get_user_binding', return_value=binding):
                with patch('app.shared.redis.RedisService.get_vault_registry', return_value=registry):
                    with patch('app.auth.api.get_endpoints_with_health') as mock_health:
                        mock_health.return_value = [
                            {"url": "https://vault.example.com:8443", "type": "tunnel", "healthy": True},
                            {"url": "http://192.168.1.100:8300", "type": "lan", "healthy": None},
                        ]
                        response = client.get(
                            "/api/v1/auth/session/vault-endpoint",
                            headers={"Authorization": "Bearer fake-token"}
                        )
    finally:
        app.dependency_overrides.pop(verify_token, None)
    
    assert response.status_code == 200
    data = response.json()
    assert data["vaultId"] == "vault-123"
    assert len(data["endpoints"]) == 2
    assert data["endpoints"][0]["healthy"] is True
    assert data["endpoints"][1]["healthy"] is None
    assert data["fallbackUrl"] == "https://fallback.net"
