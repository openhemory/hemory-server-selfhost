"""Tests for vault identity generation and persistence."""

from __future__ import annotations

import uuid

import pytest

from hemory_vault.config import VaultConfig
from hemory_vault.shared.vault_identity import get_or_create_vault_id


@pytest.fixture
def vault_config(tmp_path):
    """VaultConfig pointing at a temporary data directory."""
    return VaultConfig(vault_data_path=tmp_path, vault_id=None)


def test_first_run_generates_uuid(vault_config, tmp_path):
    """First call generates a UUID and persists it."""
    vid = get_or_create_vault_id(vault_config)
    # Must be valid UUID
    uuid.UUID(vid)
    # File must exist
    id_file = tmp_path / ".vault_id"
    assert id_file.exists()
    assert id_file.read_text().strip() == vid


def test_subsequent_run_reuses_uuid(vault_config, tmp_path):
    """Second call returns the same UUID from file."""
    vid1 = get_or_create_vault_id(vault_config)
    vid2 = get_or_create_vault_id(vault_config)
    assert vid1 == vid2


def test_env_var_override(tmp_path):
    """Config vault_id (env var) takes precedence over file."""
    fixed_id = str(uuid.uuid4())
    config = VaultConfig(vault_data_path=tmp_path, vault_id=fixed_id)
    vid = get_or_create_vault_id(config)
    assert vid == fixed_id
    # File should NOT be created
    assert not (tmp_path / ".vault_id").exists()


def test_invalid_uuid_in_config_raises(tmp_path):
    """Invalid UUID in config raises ValueError."""
    config = VaultConfig(vault_data_path=tmp_path, vault_id="not-a-uuid")
    with pytest.raises(ValueError, match="Invalid vault_id format"):
        get_or_create_vault_id(config)


def test_invalid_uuid_in_file_raises(tmp_path):
    """Invalid UUID in persisted file raises ValueError."""
    id_file = tmp_path / ".vault_id"
    id_file.write_text("garbage-value")
    config = VaultConfig(vault_data_path=tmp_path, vault_id=None)
    with pytest.raises(ValueError, match="Invalid vault_id format"):
        get_or_create_vault_id(config)


def test_empty_file_generates_new(vault_config, tmp_path):
    """Empty .vault_id file triggers new generation."""
    id_file = tmp_path / ".vault_id"
    id_file.write_text("")
    vid = get_or_create_vault_id(vault_config)
    uuid.UUID(vid)
    assert id_file.read_text().strip() == vid
