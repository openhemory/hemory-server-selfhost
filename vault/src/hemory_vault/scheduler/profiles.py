"""Resource profiles and task type registry."""

from __future__ import annotations

from hemory_vault.scheduler.models import TaskTypeConfig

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


TASK_TYPE_REGISTRY: dict[str, TaskTypeConfig] = {
    "transcription": TaskTypeConfig(
        mode="async",
        min_profile="gpu-medium",
        preferred_profile="gpu-large",
        fallback_to_cpu=True,
        estimated_duration_factor=0.3,
    ),
    "voiceprint": TaskTypeConfig(
        mode="async",
        min_profile="gpu-medium",
        preferred_profile="gpu-large",
        fallback_to_cpu=False,
    ),
    "preprocess": TaskTypeConfig(
        mode="async",
        min_profile="cpu-only",
        preferred_profile="cpu-only",
        fallback_to_cpu=True,
    ),
    "timeline_rebuild": TaskTypeConfig(
        mode="async",
        min_profile="cpu-only",
        preferred_profile="cpu-only",
        fallback_to_cpu=True,
    ),
    "batch_summarize": TaskTypeConfig(
        mode="async",
        min_profile="cpu-only",
        preferred_profile="gpu-medium",
        fallback_to_cpu=True,
    ),
    "metadata_query": TaskTypeConfig(mode="sync"),
    "config_update": TaskTypeConfig(mode="sync"),
    "search": TaskTypeConfig(mode="sync"),
}
