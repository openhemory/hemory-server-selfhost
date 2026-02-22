"""Tests for timeline filesystem operations."""

from __future__ import annotations

import json
import pytest
from pathlib import Path

from hemory_vault.shared.storage.local import LocalStorageBackend
from hemory_vault.core_data.filesystem import (
    delete_timeline,
    init_user_space,
    read_timeline,
    timeline_dir_path,
    timeline_file_path,
    verify_user_space,
    write_timeline_locked,
)


@pytest.fixture
def backend(tmp_path: Path) -> LocalStorageBackend:
    return LocalStorageBackend(tmp_path)


USER_ID = "user_abc123"


class TestTimelinePaths:
    def test_timeline_dir_path(self) -> None:
        result = timeline_dir_path(USER_ID, "2026-02-22")
        assert result == f"{USER_ID}/timeline/2026"

    def test_timeline_file_path(self) -> None:
        result = timeline_file_path(USER_ID, "2026-02-22")
        assert result == f"{USER_ID}/timeline/2026/0222.json"

    def test_timeline_file_path_different_date(self) -> None:
        result = timeline_file_path(USER_ID, "2025-12-03")
        assert result == f"{USER_ID}/timeline/2025/1203.json"

    def test_invalid_date_format_dir(self) -> None:
        with pytest.raises(ValueError, match="Invalid date format"):
            timeline_dir_path(USER_ID, "20260222")

    def test_invalid_date_format_file(self) -> None:
        with pytest.raises(ValueError, match="Invalid date format"):
            timeline_file_path(USER_ID, "2026/02/22")


class TestReadTimeline:
    def test_read_nonexistent(self, backend: LocalStorageBackend) -> None:
        result = read_timeline(backend, USER_ID, "2026-02-22")
        assert result is None

    def test_read_existing(self, backend: LocalStorageBackend) -> None:
        path = timeline_file_path(USER_ID, "2026-02-22")
        backend.makedirs(timeline_dir_path(USER_ID, "2026-02-22"))
        data = {"date": "2026-02-22", "version": 1, "segments": []}
        backend.write_text(path, json.dumps(data))

        result = read_timeline(backend, USER_ID, "2026-02-22")
        assert result is not None
        assert result["date"] == "2026-02-22"
        assert result["version"] == 1
        assert result["segments"] == []


class TestWriteTimelineLocked:
    def test_create_new_timeline(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)

        def updater(existing):
            assert existing is None
            return {
                "date": "2026-02-22",
                "version": 1,
                "updated_at": "2026-02-22T15:00:00Z",
                "segments": [],
            }

        path = write_timeline_locked(backend, USER_ID, "2026-02-22", updater)
        assert path == f"{USER_ID}/timeline/2026/0222.json"

        result = read_timeline(backend, USER_ID, "2026-02-22")
        assert result is not None
        assert result["date"] == "2026-02-22"
        assert result["version"] == 1

    def test_update_existing_timeline(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)

        # Create initial
        def create(existing):
            return {
                "date": "2026-02-22",
                "version": 1,
                "updated_at": "2026-02-22T15:00:00Z",
                "segments": [{"base_name": "20260222_143000", "status": "uploaded"}],
            }

        write_timeline_locked(backend, USER_ID, "2026-02-22", create)

        # Update
        def update(existing):
            assert existing is not None
            assert existing["version"] == 1
            existing["version"] = 2
            existing["segments"].append({"base_name": "20260222_160000", "status": "uploaded"})
            return existing

        write_timeline_locked(backend, USER_ID, "2026-02-22", update)

        result = read_timeline(backend, USER_ID, "2026-02-22")
        assert result["version"] == 2
        assert len(result["segments"]) == 2

    def test_creates_directory_if_missing(self, backend: LocalStorageBackend) -> None:
        # Don't call init_user_space — directory should be auto-created
        def updater(existing):
            return {"date": "2026-02-22", "version": 1, "segments": []}

        write_timeline_locked(backend, USER_ID, "2026-02-22", updater)
        result = read_timeline(backend, USER_ID, "2026-02-22")
        assert result is not None


class TestDeleteTimeline:
    def test_delete_existing(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)

        def updater(existing):
            return {"date": "2026-02-22", "version": 1, "segments": []}

        write_timeline_locked(backend, USER_ID, "2026-02-22", updater)

        assert delete_timeline(backend, USER_ID, "2026-02-22") is True
        assert read_timeline(backend, USER_ID, "2026-02-22") is None

    def test_delete_nonexistent(self, backend: LocalStorageBackend) -> None:
        assert delete_timeline(backend, USER_ID, "2026-02-22") is False


class TestInitUserSpaceTimeline:
    def test_init_creates_timeline_dir(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        assert backend.exists(f"{USER_ID}/timeline")

    def test_verify_creates_missing_timeline_dir(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        # Manually remove timeline dir
        import shutil
        timeline_path = backend.resolve_path(f"{USER_ID}/timeline")
        shutil.rmtree(timeline_path)
        assert not backend.exists(f"{USER_ID}/timeline")

        created = verify_user_space(backend, USER_ID)
        assert backend.exists(f"{USER_ID}/timeline")
        assert any("timeline" in p for p in created)
