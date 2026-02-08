"""Vault filesystem operations.

High-level operations for managing user spaces, conversation directories,
and all vault file types. All I/O goes through the StorageBackend.
"""

from __future__ import annotations

import json
import re
from datetime import datetime, timezone
from typing import Any, Optional

from hemory_vault.shared.storage.backend import StorageBackend


# --- Constants ---

HEMORY_MD_TEMPLATE = """# Hemory Context

<!-- This is your global context file. Edit it to provide background information
     that helps AI tools understand who you are and what you work on.
     
     Examples:
     - Your name and role
     - Projects you're working on
     - People you frequently meet with
     - Preferred communication style
-->
"""

EMPTY_REGISTRY = {"voiceprints": [], "version": 1}

CONV_ID_PATTERN = re.compile(r"^conv_(\d{8})_(\d{6})(?:_(\d{2}))?$")


# --- User Space Management ---


def init_user_space(backend: StorageBackend, user_id: str) -> None:
    """Initialize a user's data space with standard directory structure.

    Creates:
        {user_id}/hemory.md
        {user_id}/conversations/
        {user_id}/voiceprints/registry.json

    Args:
        backend: Storage backend instance.
        user_id: User identifier (hash).
    """
    base = user_id

    # Global context file
    hemory_path = backend.join(base, "hemory.md")
    if not backend.exists(hemory_path):
        backend.write_text(hemory_path, HEMORY_MD_TEMPLATE)

    # Feature domain directories
    backend.makedirs(backend.join(base, "conversations"))
    backend.makedirs(backend.join(base, "voiceprints"))

    # Voiceprint registry
    registry_path = backend.join(base, "voiceprints", "registry.json")
    if not backend.exists(registry_path):
        backend.write_text(registry_path, json.dumps(EMPTY_REGISTRY, indent=2))


def verify_user_space(backend: StorageBackend, user_id: str) -> list[str]:
    """Verify user space integrity, auto-create missing directories.

    Args:
        backend: Storage backend instance.
        user_id: User identifier (hash).

    Returns:
        List of paths that were auto-created (empty if all OK).
    """
    created: list[str] = []
    base = user_id

    required_dirs = [
        backend.join(base, "conversations"),
        backend.join(base, "voiceprints"),
    ]
    for d in required_dirs:
        if not backend.exists(d):
            backend.makedirs(d)
            created.append(d)

    # Ensure hemory.md exists
    hemory_path = backend.join(base, "hemory.md")
    if not backend.exists(hemory_path):
        backend.write_text(hemory_path, HEMORY_MD_TEMPLATE)
        created.append(hemory_path)

    # Ensure registry.json exists
    registry_path = backend.join(base, "voiceprints", "registry.json")
    if not backend.exists(registry_path):
        backend.write_text(registry_path, json.dumps(EMPTY_REGISTRY, indent=2))
        created.append(registry_path)

    return created


# --- Conversation Directory Management ---


def parse_conv_id(conv_id: str) -> Optional[dict[str, str]]:
    """Parse a conv_id into its components.

    Args:
        conv_id: e.g. "conv_20251203_140000" or "conv_20251203_140000_01"

    Returns:
        Dict with keys: date (YYYYMMDD), time (HHmmss), suffix (NN or None),
        month (YYYYMM). None if format is invalid.
    """
    m = CONV_ID_PATTERN.match(conv_id)
    if not m:
        return None
    date_str, time_str, suffix = m.group(1), m.group(2), m.group(3)
    return {
        "date": date_str,
        "time": time_str,
        "suffix": suffix,
        "month": date_str[:6],
    }


def conv_dir_path(user_id: str, conv_id: str) -> str:
    """Get the directory path for a conversation.

    Args:
        user_id: User identifier.
        conv_id: Conversation ID (conv_YYYYMMDD_HHmmss[_NN]).

    Returns:
        Relative path: "{user_id}/conversations/YYYYMM/conv_xxx/"

    Raises:
        ValueError: If conv_id format is invalid.
    """
    parsed = parse_conv_id(conv_id)
    if not parsed:
        raise ValueError(f"Invalid conv_id format: {conv_id}")
    return f"{user_id}/conversations/{parsed['month']}/{conv_id}"


def create_conversation_dir(backend: StorageBackend, user_id: str, conv_id: str) -> str:
    """Create a conversation directory.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        conv_id: Conversation ID.

    Returns:
        The relative path of the created directory.

    Raises:
        ValueError: If conv_id format is invalid.
    """
    path = conv_dir_path(user_id, conv_id)
    backend.makedirs(path)
    return path


# --- SRT File ---


def write_srt(backend: StorageBackend, user_id: str, conv_id: str, srt_content: str) -> str:
    """Write conv.srt file, preserving [spk_NN] labels.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        conv_id: Conversation ID.
        srt_content: Raw SRT content with [spk_NN] labels.

    Returns:
        Relative path of the written file.
    """
    path = f"{conv_dir_path(user_id, conv_id)}/conv.srt"
    backend.write_text(path, srt_content)
    return path


# --- meta.json ---


def write_meta(
    backend: StorageBackend,
    user_id: str,
    conv_id: str,
    meta: dict[str, Any],
) -> str:
    """Write or update meta.json for a conversation.

    On first write, creates the file. On update, merges new fields
    without overwriting existing ones.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        conv_id: Conversation ID.
        meta: Metadata dict.

    Returns:
        Relative path of the written file.
    """
    path = f"{conv_dir_path(user_id, conv_id)}/meta.json"

    if backend.exists(path):
        existing = json.loads(backend.read_text(path))
        # Merge: new fields added, existing fields preserved
        for key, value in meta.items():
            if key not in existing:
                existing[key] = value
        data = existing
    else:
        data = meta

    # Ensure version field
    data.setdefault("version", 1)

    backend.write_text(path, json.dumps(data, indent=2, ensure_ascii=False))
    return path


# --- speakers.json ---


SPK_LABEL_PATTERN = re.compile(r"\[spk_(\d+)\]")


def parse_speakers_from_srt(srt_content: str) -> dict[str, dict[str, Any]]:
    """Parse all [spk_NN] labels from SRT content.

    Args:
        srt_content: Raw SRT content.

    Returns:
        Dict mapping spk_NN label to initial speaker info:
        {"spk_00": {"name": null, "voiceprint_id": null}, ...}
    """
    labels = sorted(set(SPK_LABEL_PATTERN.findall(srt_content)))
    speakers: dict[str, dict[str, Any]] = {}
    for label_num in labels:
        key = f"spk_{label_num}"
        speakers[key] = {
            "name": None,
            "voiceprint_id": None,
        }
    return speakers


def write_speakers(
    backend: StorageBackend,
    user_id: str,
    conv_id: str,
    speakers: dict[str, dict[str, Any]],
) -> str:
    """Write speakers.json for a conversation.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        conv_id: Conversation ID.
        speakers: Speaker mapping dict.

    Returns:
        Relative path of the written file.
    """
    path = f"{conv_dir_path(user_id, conv_id)}/speakers.json"
    data = {"version": 1, "speakers": speakers}
    backend.write_text(path, json.dumps(data, indent=2, ensure_ascii=False))
    return path


def update_speaker(
    backend: StorageBackend,
    user_id: str,
    conv_id: str,
    spk_label: str,
    name: Optional[str] = None,
    voiceprint_id: Optional[str] = None,
) -> None:
    """Update a specific speaker in speakers.json.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        conv_id: Conversation ID.
        spk_label: Speaker label (e.g. "spk_00").
        name: Speaker name (if identified).
        voiceprint_id: Voiceprint ID (if matched).
    """
    path = f"{conv_dir_path(user_id, conv_id)}/speakers.json"
    data = json.loads(backend.read_text(path))

    if spk_label not in data["speakers"]:
        data["speakers"][spk_label] = {"name": None, "voiceprint_id": None}

    if name is not None:
        data["speakers"][spk_label]["name"] = name
    if voiceprint_id is not None:
        data["speakers"][spk_label]["voiceprint_id"] = voiceprint_id

    backend.write_text(path, json.dumps(data, indent=2, ensure_ascii=False))


# --- summary.md ---


def write_summary(backend: StorageBackend, user_id: str, conv_id: str, content: str) -> str:
    """Write summary.md for a conversation (overwrites if exists).

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        conv_id: Conversation ID.
        content: Summary markdown content.

    Returns:
        Relative path of the written file.
    """
    path = f"{conv_dir_path(user_id, conv_id)}/summary.md"
    backend.write_text(path, content)
    return path


# --- hemory.md (session-level) ---


def write_session_context(backend: StorageBackend, user_id: str, conv_id: str, content: str) -> str:
    """Write session-level hemory.md for a conversation.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        conv_id: Conversation ID.
        content: Context markdown content.

    Returns:
        Relative path of the written file.
    """
    path = f"{conv_dir_path(user_id, conv_id)}/hemory.md"
    backend.write_text(path, content)
    return path


# --- agents/ directory ---


def write_agent_result(
    backend: StorageBackend,
    user_id: str,
    conv_id: str,
    agent_name: str,
    content: str,
    file_ext: str = "md",
) -> str:
    """Write an agent result file with auto-incrementing sequence.

    Files are named: agents/{agent_name}_{sequence}.{ext}
    Sequence auto-increments: 001, 002, 003, ...

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        conv_id: Conversation ID.
        agent_name: Name of the agent.
        content: Result content.
        file_ext: File extension (default "md").

    Returns:
        Relative path of the written file.
    """
    agents_dir = f"{conv_dir_path(user_id, conv_id)}/agents"
    backend.makedirs(agents_dir)

    # Find next sequence number
    existing = backend.list(agents_dir)
    prefix = f"{agent_name}_"
    max_seq = 0
    for name in existing:
        if name.startswith(prefix):
            # Extract sequence number from "{agent_name}_{NNN}.{ext}"
            try:
                seq_part = name[len(prefix):].split(".")[0]
                max_seq = max(max_seq, int(seq_part))
            except (ValueError, IndexError):
                continue

    next_seq = max_seq + 1
    filename = f"{agent_name}_{next_seq:03d}.{file_ext}"
    path = f"{agents_dir}/{filename}"
    backend.write_text(path, content)
    return path


# --- voiceprints/ registry ---


def read_voiceprint_registry(backend: StorageBackend, user_id: str) -> dict[str, Any]:
    """Read the voiceprint registry.json.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.

    Returns:
        Registry dict with "voiceprints" list.
    """
    path = f"{user_id}/voiceprints/registry.json"
    if not backend.exists(path):
        return dict(EMPTY_REGISTRY)
    return json.loads(backend.read_text(path))


def write_voiceprint_registry(backend: StorageBackend, user_id: str, registry: dict[str, Any]) -> str:
    """Write the voiceprint registry.json.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        registry: Registry dict.

    Returns:
        Relative path of the written file.
    """
    path = f"{user_id}/voiceprints/registry.json"
    backend.write_text(path, json.dumps(registry, indent=2, ensure_ascii=False))
    return path


def register_voiceprint(
    backend: StorageBackend,
    user_id: str,
    voiceprint_id: str,
    name: Optional[str] = None,
) -> None:
    """Register a new voiceprint in the registry.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        voiceprint_id: Voiceprint ID (e.g. "vp_001").
        name: Optional speaker name.
    """
    registry = read_voiceprint_registry(backend, user_id)
    entry = {
        "voiceprint_id": voiceprint_id,
        "name": name,
        "created_at": datetime.now(timezone.utc).isoformat(),
    }
    registry["voiceprints"].append(entry)
    write_voiceprint_registry(backend, user_id, registry)


def update_voiceprint_name(
    backend: StorageBackend,
    user_id: str,
    voiceprint_id: str,
    name: str,
) -> bool:
    """Update the name for a voiceprint in the registry.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        voiceprint_id: Voiceprint ID to update.
        name: New speaker name.

    Returns:
        True if found and updated, False if voiceprint_id not found.
    """
    registry = read_voiceprint_registry(backend, user_id)
    for entry in registry["voiceprints"]:
        if entry["voiceprint_id"] == voiceprint_id:
            entry["name"] = name
            write_voiceprint_registry(backend, user_id, registry)
            return True
    return False
