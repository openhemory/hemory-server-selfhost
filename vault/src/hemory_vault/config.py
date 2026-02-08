"""Vault configuration module.

Loads configuration from environment variables, config file (YAML), or defaults.
"""

from __future__ import annotations

import logging
import os
from pathlib import Path
from typing import Literal, Optional

from pydantic import Field
from pydantic_settings import BaseSettings, SettingsConfigDict

logger = logging.getLogger(__name__)


class VaultConfig(BaseSettings):
    """Vault service configuration."""

    model_config = SettingsConfigDict(
        env_prefix="HEMORY_VAULT_",
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )

    # --- Storage ---
    vault_data_path: Path = Field(
        default=Path.home() / ".hemory" / "vault",
        description="Root directory for vault data storage",
    )
    storage_backend: Literal["local"] = Field(
        default="local",
        description="Storage backend type. Only 'local' supported in v1.",
    )

    # --- Server ---
    host: str = Field(default="127.0.0.1", description="Ingest API listen host")
    port: int = Field(default=8300, description="Ingest API listen port")

    # --- Authentication ---
    ingest_secret: Optional[str] = Field(
        default=None,
        description="Shared secret for ingest API authentication (legacy). None = no auth.",
    )
    router_jwks_url: str = Field(
        default="http://127.0.0.1:8033/api/v1/auth/.well-known/jwks.json",
        description="Router JWKS endpoint URL for JWT verification",
    )
    jwt_auth_enabled: bool = Field(
        default=True,
        description="Enable JWT-based auth (replaces ingest_secret when True)",
    )

    # --- Voiceprint ---
    voiceprint_enabled: bool = Field(
        default=True,
        description="Enable voiceprint matching in post-processing chain",
    )
    voiceprint_threshold: float = Field(
        default=0.75,
        description="Cosine similarity threshold for voiceprint matching",
    )

    # --- Summarize ---
    summarize_enabled: bool = Field(
        default=True,
        description="Enable LLM summary generation in post-processing chain",
    )
    llm_provider: Literal["openrouter", "custom", "disabled"] = Field(
        default="openrouter",
        description="LLM provider for summary generation",
    )
    llm_api_key: Optional[str] = Field(
        default=None,
        description="API key for LLM provider",
    )
    llm_base_url: Optional[str] = Field(
        default=None,
        description="Custom LLM API base URL (for 'custom' provider)",
    )
    llm_model: str = Field(
        default="anthropic/claude-3.5-sonnet",
        description="LLM model identifier",
    )

    # --- Data Retention ---
    retention_days: Optional[int] = Field(
        default=None,
        description="Auto-cleanup conversations older than N days. None = keep all.",
    )


def load_config() -> VaultConfig:
    """Load vault configuration from environment and defaults.
    
    Raises:
        RuntimeError: If running in production with no authentication configured.
    """
    config = VaultConfig()
    
    # Safety check: refuse to start with no auth in production
    if not config.jwt_auth_enabled and config.ingest_secret is None:
        env = os.environ.get("HEMORY_ENV", "development")
        if env in ("production", "staging"):
            raise RuntimeError(
                "FATAL: No authentication configured. "
                "Set HEMORY_VAULT_JWT_AUTH_ENABLED=true or "
                "HEMORY_VAULT_INGEST_SECRET to enable authentication."
            )
        logger.warning(
            "⚠️  Vault is running with NO AUTHENTICATION. "
            "This is only acceptable for local development. "
            "Set HEMORY_VAULT_JWT_AUTH_ENABLED=true or "
            "HEMORY_VAULT_INGEST_SECRET for production."
        )
    
    return config
