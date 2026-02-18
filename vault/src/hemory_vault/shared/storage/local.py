"""Local filesystem storage backend.

Maps relative vault paths to the local filesystem under vault_data_path.
"""

from __future__ import annotations

import shutil
import tempfile
from pathlib import Path
from typing import Iterator

from hemory_vault.shared.storage.backend import StorageBackend


class LocalStorageBackend(StorageBackend):
    """Storage backend using the local filesystem.

    All paths are resolved relative to `root_path`.
    """

    def __init__(self, root_path: Path) -> None:
        """Initialize with the vault root directory.

        Args:
            root_path: Absolute path to the vault data root (e.g. ~/.hemory/vault/).
        """
        self._root = root_path

    @property
    def root_path(self) -> Path:
        """Return the vault root directory path."""
        return self._root

    def _resolve(self, path: str) -> Path:
        """Resolve a relative path to an absolute local path.

        Args:
            path: Relative path within the vault.

        Returns:
            Absolute Path object.

        Raises:
            ValueError: If path traversal is detected.
        """
        resolved = (self._root / path).resolve()
        root_resolved = self._root.resolve()
        
        # Safety: ensure resolved path is under root (strict parent check)
        try:
            resolved.relative_to(root_resolved)
        except ValueError:
            raise ValueError(f"Path traversal detected: {path}")
        
        return resolved

    def resolve_path(self, path: str) -> Path:
        """Resolve a relative vault path to an absolute filesystem path.

        Exposed for callers that need direct filesystem access (e.g.
        streaming writes to temp files in the same directory).

        Args:
            path: Relative path within the vault.

        Returns:
            Absolute Path object.

        Raises:
            ValueError: If path traversal is detected.
        """
        return self._resolve(path)

    def read(self, path: str) -> bytes:
        """Read file contents as bytes."""
        target = self._resolve(path)
        if not target.is_file():
            raise FileNotFoundError(f"File not found: {path}")
        return target.read_bytes()

    def read_text(self, path: str, encoding: str = "utf-8") -> str:
        """Read file contents as text."""
        target = self._resolve(path)
        if not target.is_file():
            raise FileNotFoundError(f"File not found: {path}")
        return target.read_text(encoding=encoding)

    def write(self, path: str, data: bytes) -> None:
        """Write bytes to a file, creating parent dirs as needed."""
        target = self._resolve(path)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)

    def write_text(self, path: str, text: str, encoding: str = "utf-8") -> None:
        """Write text to a file, creating parent dirs as needed."""
        target = self._resolve(path)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding=encoding)

    def exists(self, path: str) -> bool:
        """Check if a file or directory exists."""
        return self._resolve(path).exists()

    def list(self, prefix: str) -> list[str]:
        """List immediate children under a directory."""
        target = self._resolve(prefix)
        if not target.is_dir():
            return []
        return sorted(entry.name for entry in target.iterdir())

    def list_recursive(self, prefix: str, pattern: str = "*") -> Iterator[str]:
        """Recursively list files matching a glob pattern."""
        target = self._resolve(prefix)
        if not target.is_dir():
            return
        root_resolved = self._root.resolve()
        for match in sorted(target.rglob(pattern)):
            if match.is_file():
                # Return path relative to vault root
                yield str(match.relative_to(root_resolved))

    def delete(self, path: str) -> None:
        """Delete a single file."""
        target = self._resolve(path)
        if not target.is_file():
            raise FileNotFoundError(f"File not found: {path}")
        target.unlink()

    def delete_tree(self, path: str) -> None:
        """Recursively delete a directory tree."""
        target = self._resolve(path)
        if target.is_dir():
            shutil.rmtree(target)

    def makedirs(self, path: str) -> None:
        """Create directory and all parents."""
        self._resolve(path).mkdir(parents=True, exist_ok=True)

    def write_stream(self, path: str, chunks: Iterator[bytes]) -> int:
        """Stream write chunks to a file atomically.

        Writes to a temporary file in the same directory, then renames
        to the target path. This ensures atomicity and keeps memory
        usage low (only one chunk in memory at a time).

        Args:
            path: Relative path within the vault root.
            chunks: Iterator yielding byte chunks.

        Returns:
            Total bytes written.
        """
        target = self._resolve(path)
        target.parent.mkdir(parents=True, exist_ok=True)

        # Write to temp file in same directory (ensures same filesystem for atomic rename)
        total_bytes = 0
        with tempfile.NamedTemporaryFile(
            mode='wb',
            dir=target.parent,
            delete=False,
            prefix='.tmp_',
            suffix=target.suffix
        ) as tmp_file:
            tmp_path = Path(tmp_file.name)
            try:
                for chunk in chunks:
                    tmp_file.write(chunk)
                    total_bytes += len(chunk)
                tmp_file.flush()
                # Atomic rename
                tmp_path.rename(target)
            except Exception:
                # Cleanup temp file on error
                tmp_path.unlink(missing_ok=True)
                raise

        return total_bytes
