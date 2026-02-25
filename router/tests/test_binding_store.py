"""
Tests for binding_store SQLite CRUD operations
"""
import os
import tempfile
import pytest
from unittest.mock import patch

# Patch config before importing binding_store
@pytest.fixture
def binding_store(tmp_path):
    """Create a binding store with a temp database"""
    db_path = str(tmp_path / "test_bindings.db")
    
    with patch("app.shared.binding_store.get_config") as mock_config:
        mock_config.return_value.binding_db_path = db_path
        
        import app.shared.binding_store as bs
        # Reset module state
        bs._db_conn = None
        conn = bs.init_binding_db()
        yield bs
        conn.close()
        bs._db_conn = None


class TestBindingStore:
    def test_create_binding(self, binding_store):
        result = binding_store.create_binding(
            user_id="user-001",
            vault_id="vault-001",
            source="self_hosted",
            vault_name="My Vault",
        )
        assert result["user_id"] == "user-001"
        assert result["vault_id"] == "vault-001"
        assert result["source"] == "self_hosted"
        assert result["vault_name"] == "My Vault"
        assert "bound_at" in result

    def test_get_binding(self, binding_store):
        binding_store.create_binding("user-002", "vault-002", "saas")
        result = binding_store.get_binding("user-002")
        assert result is not None
        assert result["vault_id"] == "vault-002"
        assert result["source"] == "saas"

    def test_get_binding_not_found(self, binding_store):
        result = binding_store.get_binding("nonexistent")
        assert result is None

    def test_list_bindings(self, binding_store):
        binding_store.create_binding("user-a", "vault-a", "saas")
        binding_store.create_binding("user-b", "vault-b", "self_hosted")
        results = binding_store.list_bindings()
        assert len(results) >= 2
        user_ids = [r["user_id"] for r in results]
        assert "user-a" in user_ids
        assert "user-b" in user_ids

    def test_create_duplicate_returns_none(self, binding_store):
        binding_store.create_binding("user-dup", "vault-1", "saas")
        result = binding_store.create_binding("user-dup", "vault-2", "saas")
        assert result is None
        # 原记录不变
        existing = binding_store.get_binding("user-dup")
        assert existing["vault_id"] == "vault-1"
