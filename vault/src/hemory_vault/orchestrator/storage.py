"""StorageClient — URI-based storage abstraction for artifact I/O.

Supports fs:// URIs for local filesystem access. S3 support is a future TODO.
"""

from __future__ import annotations

import abc
import hashlib
import logging
from pathlib import Path
from urllib.parse import urlparse

logger = logging.getLogger(__name__)

# --- URI utilities ---

def parse_uri(uri: str) -> tuple[str, str]:
    """Parse a storage URI into (scheme, path).

    Examples:
        parse_uri("fs:///data/vault/user/audio/file.aac")
        → ("fs", "/data/vault/user/audio/file.aac")

    Raises:
        ValueError: If URI scheme is unsupported.
    """
    parsed = urlparse(uri)
    scheme = parsed.scheme
    if not scheme:
        raise ValueError(f"Missing scheme in URI: {uri}")
    # fs:///path → netloc='', path='/path'
    path = parsed.path
    if parsed.netloc:
        path = f"/{parsed.netloc}{path}"
    return scheme, path


def build_fs_uri(path: str | Path) -> str:
    """Build a fs:// URI from an absolute filesystem path."""
    return f"fs://{Path(path).as_posix()}"


# --- Abstract interface ---

class StorageClient(abc.ABC):
    """Abstract storage client for reading/writing artifacts by URI."""

    @abc.abstractmethod
    def read(self, uri: str) -> bytes:
        """Read file contents from a URI.

        Raises:
            FileNotFoundError: If the file does not exist.
            ValueError: If the URI scheme is unsupported.
        """

    @abc.abstractmethod
    def write(self, uri: str, data: bytes) -> str:
        """Write data to a URI. Returns the URI written to.

        Raises:
            ValueError: If the URI scheme is unsupported.
        """

    @abc.abstractmethod
    def exists(self, uri: str) -> bool:
        """Check if a file exists at the given URI."""


# --- Filesystem backend ---

class FsStorageClient(StorageClient):
    """StorageClient implementation for fs:// URIs (local filesystem)."""

    def read(self, uri: str) -> bytes:
        scheme, path = parse_uri(uri)
        if scheme != "fs":
            raise ValueError(f"FsStorageClient only supports fs:// URIs, got {scheme}://")
        p = Path(path)
        if not p.is_file():
            raise FileNotFoundError(f"File not found: {path}")
        return p.read_bytes()

    def write(self, uri: str, data: bytes) -> str:
        scheme, path = parse_uri(uri)
        if scheme != "fs":
            raise ValueError(f"FsStorageClient only supports fs:// URIs, got {scheme}://")
        p = Path(path)
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(data)
        return uri

    def exists(self, uri: str) -> bool:
        scheme, path = parse_uri(uri)
        if scheme != "fs":
            return False
        return Path(path).exists()


def create_storage_client() -> StorageClient:
    """Create the default StorageClient (filesystem-only for now)."""
    return FsStorageClient()


def content_hash(data: bytes) -> str:
    """Compute SHA-256 content hash for artifact deduplication."""
    return hashlib.sha256(data).hexdigest()
