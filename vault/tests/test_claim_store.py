"""
Tests for claim_store — token generation, verification, expiry, and limits
"""
import time
import pytest

from hemory_vault.admin.claim_store import ClaimStore, MAX_TOKENS, _store_path


@pytest.fixture
def claim_store(tmp_path, monkeypatch):
    """Fresh file-backed ClaimStore isolated to a temp directory"""
    store_file = tmp_path / "claim_tokens.json"
    monkeypatch.setattr(
        "hemory_vault.admin.claim_store._store_path",
        lambda: store_file,
    )
    return ClaimStore()


class TestClaimStore:
    def test_generate_token(self, claim_store):
        result = claim_store.generate_token(ttl=60, vault_name="Test Vault")
        assert "token" in result
        assert result["vault_name"] == "Test Vault"
        assert result["ttl"] == 60
        assert result["expires_at"] > time.time()

    def test_verify_and_consume(self, claim_store):
        result = claim_store.generate_token(ttl=60, vault_name="Test Vault")
        token = result["token"]

        verified = claim_store.verify_and_consume(token)
        assert verified is not None
        assert verified["valid"] is True
        assert verified["vault_name"] == "Test Vault"

        # Token should be consumed (second verify fails)
        assert claim_store.verify_and_consume(token) is None

    def test_verify_invalid_token(self, claim_store):
        assert claim_store.verify_and_consume("nonexistent-token") is None

    def test_expired_token(self, claim_store):
        result = claim_store.generate_token(ttl=0, vault_name="Test")
        token = result["token"]
        time.sleep(0.1)
        assert claim_store.verify_and_consume(token) is None

    def test_max_tokens_eviction(self, claim_store):
        tokens = []
        for i in range(MAX_TOKENS + 2):
            result = claim_store.generate_token(ttl=300, vault_name=f"Vault {i}")
            tokens.append(result["token"])

        assert claim_store.active_count() <= MAX_TOKENS

        # Latest tokens should still be valid
        latest = claim_store.verify_and_consume(tokens[-1])
        assert latest is not None
        assert latest["valid"] is True

    def test_active_count(self, claim_store):
        assert claim_store.active_count() == 0
        claim_store.generate_token(ttl=300)
        claim_store.generate_token(ttl=300)
        assert claim_store.active_count() == 2

    def test_cleanup_expired(self, claim_store):
        claim_store.generate_token(ttl=0, vault_name="Expired")
        time.sleep(0.1)
        claim_store.generate_token(ttl=300, vault_name="Valid")
        assert claim_store.active_count() == 1
