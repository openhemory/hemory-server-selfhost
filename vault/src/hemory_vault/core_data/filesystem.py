"""Vault filesystem operations.

High-level operations for managing user spaces, conversation directories,
and all vault file types. All I/O goes through the StorageBackend.
"""

from __future__ import annotations

import fcntl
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

# Audio baseName pattern: YYYYMMDD_HHmmss (matches watchapp's fileName without extension)
# Audio files are stored in two-level directory: {user_id}/audio/{YYYY}/{MMDD}/
AUDIO_BASENAME_PATTERN = re.compile(r"^(\d{8})_(\d{6})$")


# --- User Space Management ---


def init_user_space(backend: StorageBackend, user_id: str) -> None:
    """Initialize a user's data space with standard directory structure.

    Creates:
        {user_id}/hemory.md
        {user_id}/conversations/
        {user_id}/audio/
        {user_id}/voiceprints/registry.json
        {user_id}/timeline/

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
    backend.makedirs(backend.join(base, "audio"))
    backend.makedirs(backend.join(base, "voiceprints"))
    backend.makedirs(backend.join(base, "timeline"))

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
        backend.join(base, "audio"),
        backend.join(base, "voiceprints"),
        backend.join(base, "timeline"),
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


# --- Audio Directory Management ---


def parse_audio_base_name(base_name: str) -> Optional[dict[str, str]]:
    """Parse an audio baseName into its components.

    Args:
        base_name: e.g. "20260129_143000"

    Returns:
        Dict with keys: date (YYYYMMDD), time (HHmmss), year (YYYY), month (YYYYMM).
        None if format is invalid.
    """
    m = AUDIO_BASENAME_PATTERN.match(base_name)
    if not m:
        return None
    date_str, time_str = m.group(1), m.group(2)
    return {
        "date": date_str,
        "time": time_str,
        "year": date_str[:4],
        "month": date_str[:6],
    }


def audio_dir_path(user_id: str, base_name: str) -> str:
    """Get the daily directory path for an audio session.

    Audio files are stored under a two-level year/date directory:
        {user_id}/audio/{YYYY}/{MMDD}/

    Args:
        user_id: User identifier.
        base_name: Audio session baseName (YYYYMMDD_HHmmss).

    Returns:
        Relative path: "{user_id}/audio/{YYYY}/{MMDD}/"

    Raises:
        ValueError: If base_name format is invalid.
    """
    parsed = parse_audio_base_name(base_name)
    if not parsed:
        raise ValueError(f"Invalid audio baseName format: {base_name}")
    year = parsed["year"]
    mmdd = parsed["date"][4:]  # MMDD from YYYYMMDD
    return f"{user_id}/audio/{year}/{mmdd}"


def audio_file_path(user_id: str, base_name: str, segment_index: int) -> str:
    """Get the full path for an audio segment file.

    Args:
        user_id: User identifier.
        base_name: Audio session baseName (YYYYMMDD_HHmmss).
        segment_index: 0 for main file, 1+ for sub-segments.

    Returns:
        Relative path: "{user_id}/audio/{YYYY}/{MMDD}/{baseName}[_{NN}].aac"

    Raises:
        ValueError: If base_name format is invalid.
    """
    dir_path = audio_dir_path(user_id, base_name)
    if segment_index == 0:
        return f"{dir_path}/{base_name}.aac"
    else:
        return f"{dir_path}/{base_name}_{segment_index:02d}.aac"


def resolve_audio_file_path(
    backend: "StorageBackend",
    user_id: str,
    base_name: str,
    segment_index: int,
) -> str:
    """Get the actual path for an audio segment file, checking .aac and .m4a.

    Prefers .aac; falls back to .m4a if .aac does not exist on disk.

    Returns:
        Relative path to the existing audio file.

    Raises:
        ValueError: If base_name format is invalid.
        FileNotFoundError: If neither .aac nor .m4a exists.
    """
    aac_path = audio_file_path(user_id, base_name, segment_index)
    if backend.exists(aac_path):
        return aac_path
    m4a_path = aac_path.rsplit(".aac", 1)[0] + ".m4a"
    if backend.exists(m4a_path):
        return m4a_path
    raise FileNotFoundError(f"Audio file not found: {aac_path} (also tried .m4a)")


def audio_metadata_path(user_id: str, base_name: str) -> str:
    """Get the path for an audio session metadata JSON file.

    Args:
        user_id: User identifier.
        base_name: Audio session baseName (YYYYMMDD_HHmmss).

    Returns:
        Relative path: "{user_id}/audio/{YYYY}/{MMDD}/{baseName}.json"

    Raises:
        ValueError: If base_name format is invalid.
    """
    dir_path = audio_dir_path(user_id, base_name)
    return f"{dir_path}/{base_name}.json"


def _legacy_audio_metadata_path(user_id: str, base_name: str) -> str:
    """Get the legacy (pre-daily-folder) metadata path.

    Old layout: {user_id}/audio/{YYYYMM}/{baseName}.json
    """
    parsed = parse_audio_base_name(base_name)
    if not parsed:
        raise ValueError(f"Invalid audio baseName format: {base_name}")
    return f"{user_id}/audio/{parsed['month']}/{base_name}.json"


def _read_legacy_audio_metadata(
    backend: StorageBackend,
    user_id: str,
    base_name: str,
) -> Optional[dict[str, Any]]:
    """Try reading metadata from the legacy path.

    Returns metadata dict if found at legacy path, None otherwise.
    """
    legacy_path = _legacy_audio_metadata_path(user_id, base_name)
    if not backend.exists(legacy_path):
        return None
    return json.loads(backend.read_text(legacy_path))


def write_audio_metadata(
    backend: StorageBackend,
    user_id: str,
    base_name: str,
    metadata: dict[str, Any],
) -> str:
    """Write or update audio session metadata JSON with file locking.

    Compatible with watchapp's RecordingSessionMetadata structure:
        {schemaVersion, sessionId, sessionStartTime, segments[]}

    Uses exclusive file locking to prevent concurrent segment uploads
    from overwriting each other's changes.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        base_name: Audio session baseName (YYYYMMDD_HHmmss).
        metadata: Metadata dict (RecordingSessionMetadata-compatible).

    Returns:
        Relative path of the written file.
    """
    from hemory_vault.shared.storage.local import LocalStorageBackend
    
    path = audio_metadata_path(user_id, base_name)
    dir_path = audio_dir_path(user_id, base_name)
    backend.makedirs(dir_path)
    
    # File locking only works with LocalStorageBackend
    if not isinstance(backend, LocalStorageBackend):
        # Fallback: no locking for non-local backends
        backend.write_text(path, json.dumps(metadata, indent=2, ensure_ascii=False))
        return path
    
    # Resolve to absolute path for file locking
    abs_path = backend.resolve_path(path)
    abs_path.parent.mkdir(parents=True, exist_ok=True)
    
    # Acquire exclusive lock, read-modify-write, release
    with open(abs_path, 'a+', encoding='utf-8') as f:
        fcntl.flock(f.fileno(), fcntl.LOCK_EX)
        try:
            # Read existing content
            f.seek(0)
            content = f.read()
            
            if content.strip():
                # File exists, merge metadata
                existing = json.loads(content)
                # Client sends complete metadata, so we replace entirely
                # (segments array is managed by client)
                data = metadata
            else:
                # New file
                data = metadata
            
            # Write back
            f.seek(0)
            f.truncate()
            json.dump(data, f, indent=2, ensure_ascii=False)
            f.flush()
        finally:
            fcntl.flock(f.fileno(), fcntl.LOCK_UN)
    
    return path


def read_audio_metadata(
    backend: StorageBackend,
    user_id: str,
    base_name: str,
) -> Optional[dict[str, Any]]:
    """Read audio session metadata JSON.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        base_name: Audio session baseName (YYYYMMDD_HHmmss).

    Returns:
        Metadata dict, or None if not found.
    """
    path = audio_metadata_path(user_id, base_name)
    if backend.exists(path):
        return json.loads(backend.read_text(path))
    # Fallback: try legacy path (audio/YYYYMM/{base}.json)
    return _read_legacy_audio_metadata(backend, user_id, base_name)


def update_audio_metadata_locked(
    backend: StorageBackend,
    user_id: str,
    base_name: str,
    updater: Any,
) -> str:
    """Atomically read-modify-write audio metadata under an exclusive file lock.

    This prevents concurrent segment uploads from overwriting each other's
    changes. The updater callable receives the existing metadata (or None
    if the file doesn't exist yet) and must return the new metadata dict.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        base_name: Audio session baseName (YYYYMMDD_HHmmss).
        updater: Callable[[Optional[dict]], dict] — receives existing
                 metadata and returns updated metadata.

    Returns:
        Relative path of the written file.
    """
    from hemory_vault.shared.storage.local import LocalStorageBackend

    path = audio_metadata_path(user_id, base_name)
    dir_path = audio_dir_path(user_id, base_name)
    backend.makedirs(dir_path)

    if not isinstance(backend, LocalStorageBackend):
        # Fallback: no locking for non-local backends
        existing = read_audio_metadata(backend, user_id, base_name)
        new_data = updater(existing)
        backend.write_text(path, json.dumps(new_data, indent=2, ensure_ascii=False))
        return path

    abs_path = backend.resolve_path(path)
    abs_path.parent.mkdir(parents=True, exist_ok=True)

    file_existed = abs_path.exists()
    
    try:
        with open(abs_path, "a+", encoding="utf-8") as f:
            # Try to acquire lock with timeout
            import time
            lock_timeout = 5.0
            start_time = time.time()
            
            while True:
                try:
                    fcntl.flock(f.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
                    break
                except BlockingIOError:
                    if time.time() - start_time > lock_timeout:
                        from fastapi import HTTPException
                        raise HTTPException(
                            status_code=503,
                            detail="Lock timeout: resource busy, please retry"
                        )
                    time.sleep(0.1)
            
            try:
                f.seek(0)
                content = f.read()
                if content.strip():
                    existing = json.loads(content)
                else:
                    # New-path file is empty/missing; try legacy path
                    existing = _read_legacy_audio_metadata(backend, user_id, base_name)

                new_data = updater(existing)

                f.seek(0)
                f.truncate()
                json.dump(new_data, f, indent=2, ensure_ascii=False)
                f.flush()
            finally:
                fcntl.flock(f.fileno(), fcntl.LOCK_UN)
    except Exception:
        # If file was newly created and updater failed, clean up empty file
        if not file_existed and abs_path.exists():
            try:
                if abs_path.stat().st_size == 0:
                    abs_path.unlink(missing_ok=True)
            except Exception:
                pass  # Best effort cleanup
        raise

    return path


async def update_audio_metadata_locked_async(
    backend: StorageBackend,
    user_id: str,
    base_name: str,
    updater: Any,
) -> str:
    """Async wrapper for update_audio_metadata_locked.
    
    Runs the synchronous file locking operation in a thread pool to avoid
    blocking the event loop during lock acquisition and file I/O.
    
    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        base_name: Audio session baseName (YYYYMMDD_HHmmss).
        updater: Callable[[Optional[dict]], dict] — receives existing
                 metadata and returns updated metadata.

    Returns:
        Relative path of the written file.
    """
    import asyncio
    return await asyncio.to_thread(
        update_audio_metadata_locked,
        backend,
        user_id,
        base_name,
        updater
    )


# --- Timeline Directory Management ---


def timeline_dir_path(user_id: str, date_str: str) -> str:
    """Get the directory path for a timeline date.

    Args:
        user_id: User identifier.
        date_str: Date string in YYYY-MM-DD format.

    Returns:
        Relative path: "{user_id}/timeline/{YYYY}/"

    Raises:
        ValueError: If date_str format is invalid.
    """
    if not re.match(r"^\d{4}-\d{2}-\d{2}$", date_str):
        raise ValueError(f"Invalid date format: {date_str}. Expected YYYY-MM-DD")
    year = date_str[:4]
    return f"{user_id}/timeline/{year}"


def timeline_file_path(user_id: str, date_str: str) -> str:
    """Get the file path for a timeline date.

    Args:
        user_id: User identifier.
        date_str: Date string in YYYY-MM-DD format.

    Returns:
        Relative path: "{user_id}/timeline/{YYYY}/{MMDD}.json"

    Raises:
        ValueError: If date_str format is invalid.
    """
    if not re.match(r"^\d{4}-\d{2}-\d{2}$", date_str):
        raise ValueError(f"Invalid date format: {date_str}. Expected YYYY-MM-DD")
    year = date_str[:4]
    mmdd = date_str[5:7] + date_str[8:10]  # Extract MMDD from YYYY-MM-DD
    return f"{user_id}/timeline/{year}/{mmdd}.json"


def read_timeline(
    backend: StorageBackend,
    user_id: str,
    date_str: str,
) -> Optional[dict[str, Any]]:
    """Read a daily timeline JSON file.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        date_str: Date string in YYYY-MM-DD format.

    Returns:
        Timeline dict, or None if not found.
    """
    path = timeline_file_path(user_id, date_str)
    if not backend.exists(path):
        return None
    return json.loads(backend.read_text(path))


def write_timeline_locked(
    backend: StorageBackend,
    user_id: str,
    date_str: str,
    updater: Any,
) -> str:
    """Atomically read-modify-write a daily timeline JSON under an exclusive file lock.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        date_str: Date string in YYYY-MM-DD format.
        updater: Callable[[Optional[dict]], dict] — receives existing
                 timeline data (or None) and returns updated data.

    Returns:
        Relative path of the written file.
    """
    from hemory_vault.shared.storage.local import LocalStorageBackend

    path = timeline_file_path(user_id, date_str)
    dir_path = timeline_dir_path(user_id, date_str)
    backend.makedirs(dir_path)

    if not isinstance(backend, LocalStorageBackend):
        # Fallback: no locking for non-local backends
        existing = read_timeline(backend, user_id, date_str)
        new_data = updater(existing)
        backend.write_text(path, json.dumps(new_data, indent=2, ensure_ascii=False))
        return path

    abs_path = backend.resolve_path(path)
    abs_path.parent.mkdir(parents=True, exist_ok=True)

    with open(abs_path, "a+", encoding="utf-8") as f:
        fcntl.flock(f.fileno(), fcntl.LOCK_EX)
        try:
            f.seek(0)
            content = f.read()
            if content.strip():
                existing = json.loads(content)
            else:
                existing = None

            new_data = updater(existing)

            f.seek(0)
            f.truncate()
            json.dump(new_data, f, indent=2, ensure_ascii=False)
            f.flush()
        finally:
            fcntl.flock(f.fileno(), fcntl.LOCK_UN)

    return path


def delete_timeline(
    backend: StorageBackend,
    user_id: str,
    date_str: str,
) -> bool:
    """Delete a daily timeline JSON file.

    Args:
        backend: Storage backend instance.
        user_id: User identifier.
        date_str: Date string in YYYY-MM-DD format.

    Returns:
        True if file existed and was deleted, False if not found.
    """
    path = timeline_file_path(user_id, date_str)
    if not backend.exists(path):
        return False
    backend.delete(path)
    return True
