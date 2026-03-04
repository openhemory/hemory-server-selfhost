"""Resource profiles and step type registry for the orchestrator."""

from __future__ import annotations

from pydantic import BaseModel


class StepTypeConfig(BaseModel):
    """Configuration for a step type in the DAG."""
    min_profile: str = "cpu-only"
    preferred_profile: str = "cpu-only"
    fallback_to_cpu: bool = True
    max_retries: int = 3
    estimated_duration_s: float = 60.0
    provider: str | None = None  # e.g. "azure_asr" for circuit breaker
    execution: str = "worker"  # "worker" or "vault" (vault = execute in-process via pi-bridge)


PROFILE_RANK: dict[str, int] = {
    "cpu-only": 0,
    "gpu-medium": 1,
    "gpu-large": 2,
}


def profile_rank(profile: str) -> int:
    return PROFILE_RANK.get(profile, -1)


def profile_gte(a: str, b: str) -> bool:
    """Return True if profile `a` >= profile `b`."""
    return profile_rank(a) >= profile_rank(b)


STEP_TYPE_REGISTRY: dict[str, StepTypeConfig] = {
    # --- Legacy step types (transcription DAG) ---
    "preprocess": StepTypeConfig(
        min_profile="cpu-only",
        preferred_profile="cpu-only",
        fallback_to_cpu=True,
        estimated_duration_s=30.0,
    ),
    "asr_segment": StepTypeConfig(
        min_profile="gpu-medium",
        preferred_profile="gpu-large",
        fallback_to_cpu=True,
        max_retries=3,
        estimated_duration_s=120.0,
        provider="azure_asr",
    ),
    "merge": StepTypeConfig(
        min_profile="cpu-only",
        preferred_profile="cpu-only",
        fallback_to_cpu=True,
        estimated_duration_s=10.0,
    ),
    "voiceprint": StepTypeConfig(
        min_profile="gpu-medium",
        preferred_profile="gpu-large",
        fallback_to_cpu=False,
        max_retries=2,
        estimated_duration_s=60.0,
    ),
    # --- Five-step pipeline types (audio_processing DAG) ---
    "preprocess_asr": StepTypeConfig(
        min_profile="cpu-only",
        preferred_profile="cpu-only",
        fallback_to_cpu=True,
        estimated_duration_s=120.0,
    ),
    "conversation_segmentation": StepTypeConfig(
        min_profile="cpu-only",
        preferred_profile="cpu-only",
        fallback_to_cpu=True,
        max_retries=3,
        estimated_duration_s=30.0,
        provider="hemory_llm",
        execution="vault",
    ),
    "professional_asr": StepTypeConfig(
        min_profile="gpu-medium",
        preferred_profile="gpu-large",
        fallback_to_cpu=True,
        max_retries=3,
        estimated_duration_s=180.0,
        provider="asr_service",
    ),
    "voiceprint_clustering": StepTypeConfig(
        min_profile="gpu-medium",
        preferred_profile="gpu-large",
        fallback_to_cpu=False,
        max_retries=2,
        estimated_duration_s=60.0,
    ),
    "voiceprint_matching": StepTypeConfig(
        min_profile="cpu-only",
        preferred_profile="cpu-only",
        fallback_to_cpu=True,
        max_retries=2,
        estimated_duration_s=30.0,
    ),
    # --- LLM step types (executed in Vault via pi-bridge) ---
    "llm_process": StepTypeConfig(
        min_profile="cpu-only",
        preferred_profile="cpu-only",
        fallback_to_cpu=True,
        max_retries=3,
        estimated_duration_s=60.0,
        provider="hemory_llm",
        execution="vault",
    ),
    "content_enrichment": StepTypeConfig(
        min_profile="cpu-only",
        preferred_profile="cpu-only",
        fallback_to_cpu=True,
        max_retries=3,
        estimated_duration_s=60.0,
        provider="hemory_llm",
        execution="vault",
    ),
    "image_generation": StepTypeConfig(
        min_profile="cpu-only",
        preferred_profile="cpu-only",
        fallback_to_cpu=True,
        max_retries=2,
        estimated_duration_s=30.0,
        provider="hemory_image",
        execution="vault",
    ),
}
