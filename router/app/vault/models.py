"""
Vault Registry Models

Wire format: camelCase (iOS 兼容)
"""
from __future__ import annotations

from enum import Enum
from typing import Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator


def to_camel(string: str) -> str:
    """snake_case → camelCase"""
    parts = string.split("_")
    return parts[0] + "".join(word.capitalize() for word in parts[1:])


class CamelModel(BaseModel):
    model_config = ConfigDict(
        alias_generator=to_camel,
        populate_by_name=True,
        from_attributes=True,
    )


class EndpointType(str, Enum):
    TUNNEL = "tunnel"
    LAN = "lan"
    LOOPBACK = "loopback"


# --- Registration Request/Response ---

class EndpointEntry(BaseModel):
    """A single endpoint in a registration request."""
    url: str = Field(..., description="Endpoint URL (http/https)")
    type: EndpointType = Field(..., description="Endpoint type")

    @field_validator("url")
    @classmethod
    def validate_url(cls, v: str) -> str:
        v = v.rstrip("/")
        if not v.startswith(("http://", "https://")):
            raise ValueError(f"URL must start with http:// or https://, got: {v}")
        return v


class VaultRegisterRequest(CamelModel):
    """Vault registration request body."""
    vault_id: str = Field(..., min_length=1, description="Vault instance UUID")
    endpoints: list[EndpointEntry] = Field(..., min_length=1, description="Endpoint list")


class VaultRegisterResponse(CamelModel):
    """Vault registration response."""
    message: str = Field(default="Vault registered")
    vault_id: str = Field(..., description="Registered vault ID")


# --- Endpoint Query Response ---

class VaultEndpointItem(CamelModel):
    """A single endpoint with health status for client consumption."""
    url: str
    type: str
    healthy: Optional[bool] = Field(None, description="Health status: true/false/null")


class VaultEndpointListResponse(CamelModel):
    """Response for vault endpoint discovery query."""
    vault_id: Optional[str] = Field(None, description="Vault instance ID")
    endpoints: list[VaultEndpointItem] = Field(default_factory=list)
    registered_at: Optional[str] = Field(None, description="Registration timestamp (ISO 8601)")
    fallback_url: str = Field(..., description="Fallback vault URL from config")
    bound: bool = Field(False, description="Whether user is bound to a vault")


# --- Binding Request/Response ---

class VaultBindRequest(CamelModel):
    """Vault binding request body."""
    vault_id: Optional[str] = Field(None, description="Vault ID (required for self_hosted)")
    claim_token: Optional[str] = Field(None, description="Claim token from QR code (required for self_hosted)")
    source: str = Field(..., description="Binding source: self_hosted | saas")


class VaultBindResponse(CamelModel):
    """Vault binding response."""
    bound: bool = Field(True)
    vault_id: str = Field(..., description="Bound vault ID")
    vault_name: Optional[str] = Field(None, description="Vault display name")
    source: str = Field(..., description="Binding source")
    vault_endpoint: Optional[str] = Field(None, description="Preferred vault endpoint URL")


class VaultBindingStatusResponse(CamelModel):
    """Vault binding status query response."""
    bound: bool = Field(..., description="Whether user is bound")
    vault_id: Optional[str] = Field(None, description="Bound vault ID")
    vault_name: Optional[str] = Field(None, description="Vault display name")
    source: Optional[str] = Field(None, description="Binding source")
    bound_at: Optional[str] = Field(None, description="Binding timestamp (ISO 8601)")
