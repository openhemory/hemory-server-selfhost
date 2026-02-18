"""Storage Backend abstraction layer.

All file I/O in vault goes through this interface, making the storage
backend replaceable (local filesystem now, S3 in the future).

Note: index.db (SQLite) does NOT go through this layer — it always
lives on the local filesystem.
"""

from __future__ import annotations

import abc
from pathlib import PurePosixPath
from typing import Iterator


class StorageBackend(abc.ABC):
    """Abstract storage backend interface.

    All paths are relative to the vault root (e.g. "{user_id}/conversations/...").
    Implementations map these to the actual storage location.
    """

    @abc.abstractmethod
    def read(self, path: str) -> bytes:
        """Read the entire contents of a file.

        Args:
            path: Relative path within the vault root.

        Returns:
            File contents as bytes.

        Raises:
            FileNotFoundError: If the file does not exist.
        """

    @abc.abstractmethod
    def read_text(self, path: str, encoding: str = "utf-8") -> str:
        """Read the entire contents of a text file.

        Args:
            path: Relative path within the vault root.
            encoding: Text encoding (default utf-8).

        Returns:
            File contents as string.

        Raises:
            FileNotFoundError: If the file does not exist.
        """

    @abc.abstractmethod
    def write(self, path: str, data: bytes) -> None:
        """Write data to a file, creating parent directories as needed.

        Args:
            path: Relative path within the vault root.
            data: File contents as bytes.
        """

    @abc.abstractmethod
    def write_text(self, path: str, text: str, encoding: str = "utf-8") -> None:
        """Write text to a file, creating parent directories as needed.

        Args:
            path: Relative path within the vault root.
            text: File contents as string.
            encoding: Text encoding (default utf-8).
        """

    @abc.abstractmethod
    def exists(self, path: str) -> bool:
        """Check if a file or directory exists.

        Args:
            path: Relative path within the vault root.

        Returns:
            True if the path exists.
        """

    @abc.abstractmethod
    def list(self, prefix: str) -> list[str]:
        """List immediate children under a prefix (directory).

        Args:
            prefix: Relative directory path (e.g. "{user_id}/conversations/202512/").

        Returns:
            List of child names (not full paths).
        """

    @abc.abstractmethod
    def list_recursive(self, prefix: str, pattern: str = "*") -> Iterator[str]:
        """Recursively list all files under a prefix matching a pattern.

        Args:
            prefix: Relative directory path.
            pattern: Glob pattern to match (default "*" = all files).

        Yields:
            Relative paths (from vault root) of matching files.
        """

    @abc.abstractmethod
    def delete(self, path: str) -> None:
        """Delete a file.

        Args:
            path: Relative path within the vault root.

        Raises:
            FileNotFoundError: If the file does not exist.
        """

    @abc.abstractmethod
    def delete_tree(self, path: str) -> None:
        """Recursively delete a directory and all its contents.

        Args:
            path: Relative directory path within the vault root.
        """

    @abc.abstractmethod
    def makedirs(self, path: str) -> None:
        """Create a directory and all parent directories.

        Args:
            path: Relative directory path within the vault root.
        """

    def write_stream(self, path: str, chunks: Iterator[bytes]) -> int:
        """Write data from an iterator of byte chunks, streaming to storage.

        Default implementation collects all chunks and calls write().
        Subclasses should override for true streaming (e.g. write to temp
        file then rename).

        Args:
            path: Relative path within the vault root.
            chunks: Iterator yielding byte chunks.

        Returns:
            Total bytes written.
        """
        parts = list(chunks)
        data = b"".join(parts)
        self.write(path, data)
        return len(data)

    # --- Convenience helpers ---

    def join(self, *parts: str) -> str:
        """Join path parts using forward slashes (portable across backends).

        Args:
            *parts: Path components to join.

        Returns:
            Joined path string.
        """
        return str(PurePosixPath(*parts))
