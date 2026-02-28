"""Vault configuration module.

Loads configuration from environment variables, config file (YAML), or defaults.
"""

from __future__ import annotations

import logging
import os
from enum import Enum
from pathlib import Path
from typing import Literal, Optional

from pydantic import BaseModel, Field, field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

logger = logging.getLogger(__name__)


class EndpointType(str, Enum):
    """Vault endpoint type for client selection."""
    TUNNEL = "tunnel"
    LAN = "lan"
    LOOPBACK = "loopback"


class EndpointConfig(BaseModel):
    """A single vault endpoint declaration."""
    url: str = Field(..., description="Endpoint URL (http/https)")
    type: EndpointType = Field(..., description="Endpoint type")

    @field_validator("url")
    @classmethod
    def validate_url(cls, v: str) -> str:
        v = v.rstrip("/")
        if not v.startswith(("http://", "https://")):
            raise ValueError(f"Endpoint URL must start with http:// or https://, got: {v}")
        return v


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

    @field_validator("vault_data_path", mode="before")
    @classmethod
    def expand_vault_data_path(cls, v: str | Path) -> Path:
        """Expand ~ and resolve to absolute path."""
        return Path(v).expanduser().resolve()
    storage_backend: Literal["local"] = Field(
        default="local",
        description="Storage backend type. Only 'local' supported in v1.",
    )

    # --- Server ---
    host: str = Field(default="0.0.0.0", description="Ingest API listen host")
    port: int = Field(default=8034, description="Ingest API listen port")

    # --- Authentication ---
    ingest_secret: Optional[str] = Field(
        default=None,
        description="Shared secret for ingest API authentication (legacy). None = no auth.",
    )
    router_jwks_url: str = Field(
        default="https://hemory.net/api/v1/auth/.well-known/jwks.json",
        description="Router JWKS endpoint URL for JWT verification",
    )
    jwt_auth_enabled: bool = Field(
        default=True,
        description="Enable JWT-based auth (replaces ingest_secret when True)",
    )

    # --- Session Validation ---
    session_validate_enabled: bool = Field(
        default=False,
        description="Enable session callback validation for write operations",
    )
    router_session_validate_url: str = Field(
        default="https://hemory.net/api/v1/auth/session/validate",
        description="Router session validate endpoint URL",
    )
    router_service_token: str = Field(
        default="",
        description="Service token for Router session validate callback",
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

    # --- Task Orchestration ---
    task_db_path: Optional[Path] = Field(
        default=None,
        description="Task database path. Default: {vault_data_path}/.tasks.db",
    )
    max_concurrent_tasks_global: int = Field(
        default=100,
        description="Global max concurrent tasks",
    )
    max_tasks_per_user: int = Field(
        default=10,
        description="Max concurrent tasks per user (fairness)",
    )
    worker_heartbeat_timeout_s: int = Field(
        default=60,
        description="Worker heartbeat timeout in seconds, mark offline after",
    )
    task_assignment_timeout_s: int = Field(
        default=1200,
        description="Task assignment timeout in seconds, re-queue after",
    )
    resource_profiles_order: list[str] = Field(
        default=["cpu-only", "gpu-medium", "gpu-large"],
        description="Resource profile ordering (low to high)",
    )

    # --- Orchestrator (Job/Step DAG) ---
    jobs_db_path: Optional[Path] = Field(
        default=None,
        description="Jobs database path. Default: {vault_data_path}/.jobs.db",
    )
    max_concurrent_jobs_global: int = Field(
        default=100,
        description="Global max concurrent jobs",
    )
    max_jobs_per_user: int = Field(
        default=10,
        description="Max concurrent jobs per user",
    )
    step_lease_timeout_s: int = Field(
        default=1200,
        description="Step lease timeout in seconds, re-queue after",
    )
    task_pipeline: Literal["scheduler", "orchestrator"] = Field(
        default="scheduler",
        description="Which task pipeline to use: 'scheduler' (legacy) or 'orchestrator' (new DAG). Only one is active at a time.",
    )

    # --- External Cloud Protection ---
    azure_asr_max_concurrent: int = Field(
        default=5,
        description="Max concurrent Azure ASR steps",
    )
    azure_asr_circuit_breaker_threshold: int = Field(
        default=5,
        description="Consecutive failures before circuit opens",
    )
    azure_asr_circuit_breaker_cooldown_s: int = Field(
        default=60,
        description="Circuit breaker cooldown in seconds",
    )

    # --- Data Retention ---
    retention_days: Optional[int] = Field(
        default=None,
        description="Auto-cleanup conversations older than N days. None = keep all.",
    )

    # --- Vault Registration ---
    vault_id: Optional[str] = Field(
        default=None,
        description="Vault instance ID (UUID). Auto-generated if not set.",
    )
    registration_enabled: bool = Field(
        default=True,
        description="Enable vault endpoint registration with Router",
    )
    registration_endpoints: list[EndpointConfig] = Field(
        default_factory=list,
        description="Additional endpoints to register (e.g., custom tunnel addresses)",
    )
    router_url: str = Field(
        default="https://hemory.net",
        description="Router base URL for registration API",
    )
    router_public_url: str = Field(
        default="https://hemory.net",
        description="Router public URL (legacy). Tunnel endpoint now uses https://{vault_id[-12:]}.hemory.net",
    )

    # --- Admin / Claim ---
    admin_password: Optional[str] = Field(
        default=None,
        description="Admin password for claim management page (HTTP Basic Auth). None = admin disabled.",
    )
    vault_name: str = Field(
        default="Hemory Vault",
        description="Human-readable vault display name (shown in QR claim flow)",
    )
    claim_token_ttl: int = Field(
        default=300,
        description="Claim token TTL in seconds (default 5 minutes)",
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
    
    # Safety check: JWT mode requires ingest_secret for internal/worker endpoints
    if config.jwt_auth_enabled and not config.ingest_secret:
        env = os.environ.get("HEMORY_ENV", "development")
        if env in ("production", "staging"):
            raise RuntimeError(
                "FATAL: jwt_auth_enabled=true but ingest_secret is not set. "
                "Internal endpoints (/internal/*) and Worker task endpoints "
                "require HEMORY_VAULT_INGEST_SECRET for service-to-service auth."
            )
        logger.warning(
            "⚠️  JWT auth enabled but ingest_secret is not set. "
            "Internal endpoints and Worker task endpoints will have NO authentication. "
            "Set HEMORY_VAULT_INGEST_SECRET for production."
        )
    
    return config
