"""Tests for Storage Backend abstraction and LocalStorageBackend."""

from __future__ import annotations

import pytest
from pathlib import Path

from hemory_vault.shared.storage.local import LocalStorageBackend


@pytest.fixture
def storage(tmp_path: Path) -> LocalStorageBackend:
    """Create a LocalStorageBackend with a temporary root."""
    return LocalStorageBackend(tmp_path)


class TestLocalStorageBackend:
    """Tests for LocalStorageBackend."""

    def test_write_and_read_text(self, storage: LocalStorageBackend) -> None:
        storage.write_text("test.txt", "hello world")
        assert storage.read_text("test.txt") == "hello world"

    def test_write_and_read_bytes(self, storage: LocalStorageBackend) -> None:
        data = b"\x00\x01\x02\x03"
        storage.write("test.bin", data)
        assert storage.read("test.bin") == data

    def test_write_creates_parent_dirs(self, storage: LocalStorageBackend) -> None:
        storage.write_text("a/b/c/deep.txt", "deep")
        assert storage.read_text("a/b/c/deep.txt") == "deep"

    def test_exists(self, storage: LocalStorageBackend) -> None:
        assert not storage.exists("nope.txt")
        storage.write_text("yes.txt", "here")
        assert storage.exists("yes.txt")

    def test_exists_directory(self, storage: LocalStorageBackend) -> None:
        storage.makedirs("mydir")
        assert storage.exists("mydir")

    def test_list(self, storage: LocalStorageBackend) -> None:
        storage.write_text("dir/a.txt", "a")
        storage.write_text("dir/b.txt", "b")
        storage.makedirs("dir/subdir")
        children = storage.list("dir")
        assert sorted(children) == ["a.txt", "b.txt", "subdir"]

    def test_list_empty_dir(self, storage: LocalStorageBackend) -> None:
        storage.makedirs("empty")
        assert storage.list("empty") == []

    def test_list_nonexistent(self, storage: LocalStorageBackend) -> None:
        assert storage.list("nope") == []

    def test_list_recursive(self, storage: LocalStorageBackend) -> None:
        storage.write_text("root/a.txt", "a")
        storage.write_text("root/sub/b.txt", "b")
        storage.write_text("root/sub/deep/c.txt", "c")
        files = list(storage.list_recursive("root"))
        assert len(files) == 3
        assert any("a.txt" in f for f in files)
        assert any("b.txt" in f for f in files)
        assert any("c.txt" in f for f in files)

    def test_list_recursive_with_pattern(self, storage: LocalStorageBackend) -> None:
        storage.write_text("root/a.txt", "a")
        storage.write_text("root/b.json", "b")
        files = list(storage.list_recursive("root", "*.json"))
        assert len(files) == 1
        assert "b.json" in files[0]

    def test_delete(self, storage: LocalStorageBackend) -> None:
        storage.write_text("del.txt", "bye")
        assert storage.exists("del.txt")
        storage.delete("del.txt")
        assert not storage.exists("del.txt")

    def test_delete_nonexistent_raises(self, storage: LocalStorageBackend) -> None:
        with pytest.raises(FileNotFoundError):
            storage.delete("nope.txt")

    def test_delete_tree(self, storage: LocalStorageBackend) -> None:
        storage.write_text("tree/a.txt", "a")
        storage.write_text("tree/sub/b.txt", "b")
        assert storage.exists("tree/a.txt")
        storage.delete_tree("tree")
        assert not storage.exists("tree")

    def test_makedirs(self, storage: LocalStorageBackend) -> None:
        storage.makedirs("x/y/z")
        assert storage.exists("x/y/z")

    def test_makedirs_idempotent(self, storage: LocalStorageBackend) -> None:
        storage.makedirs("x/y")
        storage.makedirs("x/y")  # Should not raise
        assert storage.exists("x/y")

    def test_join(self, storage: LocalStorageBackend) -> None:
        assert storage.join("a", "b", "c") == "a/b/c"

    def test_read_nonexistent_raises(self, storage: LocalStorageBackend) -> None:
        with pytest.raises(FileNotFoundError):
            storage.read("nope.txt")

    def test_read_text_nonexistent_raises(self, storage: LocalStorageBackend) -> None:
        with pytest.raises(FileNotFoundError):
            storage.read_text("nope.txt")

    def test_path_traversal_blocked(self, storage: LocalStorageBackend) -> None:
        with pytest.raises(ValueError, match="Path traversal"):
            storage.read_text("../../etc/passwd")

    def test_path_traversal_write_blocked(self, storage: LocalStorageBackend) -> None:
        with pytest.raises(ValueError, match="Path traversal"):
            storage.write_text("../outside.txt", "bad")
