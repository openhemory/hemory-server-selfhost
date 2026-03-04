"""Data models for LLM client responses."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any


@dataclass
class LLMUsage:
    prompt_tokens: int = 0
    completion_tokens: int = 0
    total_tokens: int = 0


@dataclass
class LLMResponse:
    content: str
    model: str
    provider: str
    usage: LLMUsage = field(default_factory=LLMUsage)
    finish_reason: str = "stop"


@dataclass
class AgentStep:
    iteration: int
    tool_calls: list[dict[str, Any]] = field(default_factory=list)
    usage: dict[str, Any] | None = None


@dataclass
class AgentResult:
    status: str  # "completed" | "max_iterations"
    output: str
    steps: list[AgentStep] = field(default_factory=list)
    total_usage: LLMUsage = field(default_factory=LLMUsage)


@dataclass
class ImageResult:
    image_base64: str
    mime_type: str = "image/png"


class LLMTimeoutError(Exception):
    """Raised when pi-bridge request times out."""


class LLMUnavailableError(Exception):
    """Raised when pi-bridge is not reachable."""
