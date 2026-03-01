"""Tests for orchestrator storage client and URI utilities."""

import pytest

from hemory_vault.orchestrator.storage import (
    FsStorageClient,
    build_fs_uri,
    content_hash,
    parse_uri,
)


class TestParseUri:
    def test_fs_scheme(self):
        scheme, path = parse_uri("fs:///data/vault/user/audio/file.aac")
        assert scheme == "fs"
        assert path == "/data/vault/user/audio/file.aac"

    def test_missing_scheme_raises(self):
        with pytest.raises(ValueError, match="Missing scheme"):
            parse_uri("/no/scheme/path")

    def test_netloc_included_in_path(self):
        scheme, path = parse_uri("fs://host/data/file.txt")
        assert scheme == "fs"
        assert path == "/host/data/file.txt"


class TestBuildFsUri:
    def test_absolute_path(self):
        uri = build_fs_uri("/data/vault/audio.aac")
        assert uri == "fs:///data/vault/audio.aac"

    def test_relative_path(self):
        uri = build_fs_uri("relative/path.txt")
        assert uri.startswith("fs://")
        assert "relative/path.txt" in uri


class TestFsStorageClient:
    def test_write_and_read(self, tmp_path):
        client = FsStorageClient()
        uri = build_fs_uri(tmp_path / "test.bin")
        data = b"hello world"
        returned = client.write(uri, data)
        assert returned == uri
        assert client.read(uri) == data

    def test_read_nonexistent_raises(self, tmp_path):
        client = FsStorageClient()
        uri = build_fs_uri(tmp_path / "nope.bin")
        with pytest.raises(FileNotFoundError):
            client.read(uri)

    def test_read_non_fs_scheme_raises(self):
        client = FsStorageClient()
        with pytest.raises(ValueError, match="only supports fs://"):
            client.read("s3://bucket/key")

    def test_write_non_fs_scheme_raises(self):
        client = FsStorageClient()
        with pytest.raises(ValueError, match="only supports fs://"):
            client.write("s3://bucket/key", b"data")

    def test_exists(self, tmp_path):
        client = FsStorageClient()
        uri = build_fs_uri(tmp_path / "exists.bin")
        assert not client.exists(uri)
        client.write(uri, b"x")
        assert client.exists(uri)

    def test_exists_non_fs_returns_false(self):
        client = FsStorageClient()
        assert not client.exists("s3://bucket/key")

    def test_write_creates_parent_dirs(self, tmp_path):
        client = FsStorageClient()
        uri = build_fs_uri(tmp_path / "a" / "b" / "c" / "deep.bin")
        client.write(uri, b"nested")
        assert client.read(uri) == b"nested"


class TestContentHash:
    def test_deterministic(self):
        data = b"consistent data"
        assert content_hash(data) == content_hash(data)

    def test_sha256_format(self):
        h = content_hash(b"test")
        assert len(h) == 64
        assert all(c in "0123456789abcdef" for c in h)

    def test_different_data_different_hash(self):
        assert content_hash(b"aaa") != content_hash(b"bbb")
