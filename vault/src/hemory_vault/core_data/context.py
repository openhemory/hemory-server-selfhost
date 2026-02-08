"""Context management - hemory.md merge logic.

Manages two-level context: global hemory.md + session-level hemory.md.
Session-level takes priority over global when merging.
"""

from __future__ import annotations

from typing import Optional

from hemory_vault.shared.storage.backend import StorageBackend
from hemory_vault.core_data.filesystem import conv_dir_path


def read_global_context(backend: StorageBackend, user_id: str) -> str:
    """Read the global hemory.md for a user.

    Args:
        backend: Storage backend.
        user_id: User identifier.

    Returns:
        Global context content, or empty string if not found.
    """
    path = f"{user_id}/hemory.md"
    if backend.exists(path):
        return backend.read_text(path)
    return ""


def read_session_context(
    backend: StorageBackend,
    user_id: str,
    conv_id: str,
) -> str:
    """Read the session-level hemory.md for a conversation.

    Args:
        backend: Storage backend.
        user_id: User identifier.
        conv_id: Conversation ID.

    Returns:
        Session context content, or empty string if not found.
    """
    path = f"{conv_dir_path(user_id, conv_id)}/hemory.md"
    if backend.exists(path):
        return backend.read_text(path)
    return ""


def merge_context(
    backend: StorageBackend,
    user_id: str,
    conv_id: Optional[str] = None,
) -> str:
    """Merge global and session-level context.

    The merged output places global context first, then session context.
    Session-level context takes priority (appears after global, so AI tools
    see it as more recent/specific).

    Args:
        backend: Storage backend.
        user_id: User identifier.
        conv_id: Conversation ID (if None, returns only global context).

    Returns:
        Merged context string.
    """
    global_ctx = read_global_context(backend, user_id)

    if not conv_id:
        return global_ctx

    session_ctx = read_session_context(backend, user_id, conv_id)

    if not global_ctx and not session_ctx:
        return ""
    if not session_ctx:
        return global_ctx
    if not global_ctx:
        return session_ctx

    # Merge: global first, then session (session takes priority)
    return f"""{global_ctx.rstrip()}

---

## Session Context

{session_ctx.strip()}
"""
