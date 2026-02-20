"""Tests for filesystem storage operations."""

from __future__ import annotations

import json
import pytest
from pathlib import Path

from hemory_vault.shared.storage.local import LocalStorageBackend
from hemory_vault.core_data.filesystem import (
    _legacy_audio_metadata_path,
    _read_legacy_audio_metadata,
    audio_dir_path,
    audio_file_path,
    audio_metadata_path,
    conv_dir_path,
    create_conversation_dir,
    init_user_space,
    parse_audio_base_name,
    parse_conv_id,
    parse_speakers_from_srt,
    read_audio_metadata,
    read_voiceprint_registry,
    register_voiceprint,
    update_audio_metadata_locked,
    update_speaker,
    update_voiceprint_name,
    verify_user_space,
    write_agent_result,
    write_audio_metadata,
    write_meta,
    write_session_context,
    write_speakers,
    write_srt,
    write_summary,
)


@pytest.fixture
def backend(tmp_path: Path) -> LocalStorageBackend:
    return LocalStorageBackend(tmp_path)


USER_ID = "user_abc123"
CONV_ID = "conv_20251203_140000"


class TestParseConvId:
    def test_basic(self) -> None:
        result = parse_conv_id("conv_20251203_140000")
        assert result == {"date": "20251203", "time": "140000", "suffix": None, "month": "202512"}

    def test_with_suffix(self) -> None:
        result = parse_conv_id("conv_20251203_140000_01")
        assert result is not None
        assert result["suffix"] == "01"

    def test_invalid(self) -> None:
        assert parse_conv_id("invalid") is None
        assert parse_conv_id("conv_2025_140000") is None
        assert parse_conv_id("") is None


class TestConvDirPath:
    def test_basic(self) -> None:
        path = conv_dir_path(USER_ID, CONV_ID)
        assert path == f"{USER_ID}/conversations/202512/conv_20251203_140000"

    def test_invalid_raises(self) -> None:
        with pytest.raises(ValueError):
            conv_dir_path(USER_ID, "bad_id")


class TestInitUserSpace:
    def test_creates_structure(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)

        assert backend.exists(f"{USER_ID}/hemory.md")
        assert backend.exists(f"{USER_ID}/conversations")
        assert backend.exists(f"{USER_ID}/audio")
        assert backend.exists(f"{USER_ID}/voiceprints")
        assert backend.exists(f"{USER_ID}/voiceprints/registry.json")

        # Check hemory.md content
        content = backend.read_text(f"{USER_ID}/hemory.md")
        assert "Hemory Context" in content

        # Check registry.json
        registry = json.loads(backend.read_text(f"{USER_ID}/voiceprints/registry.json"))
        assert registry["voiceprints"] == []
        assert registry["version"] == 1

    def test_idempotent(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        # Modify hemory.md
        backend.write_text(f"{USER_ID}/hemory.md", "custom content")
        # Re-init should not overwrite
        init_user_space(backend, USER_ID)
        assert backend.read_text(f"{USER_ID}/hemory.md") == "custom content"


class TestVerifyUserSpace:
    def test_creates_missing(self, backend: LocalStorageBackend) -> None:
        created = verify_user_space(backend, USER_ID)
        assert len(created) > 0
        assert backend.exists(f"{USER_ID}/conversations")
        assert backend.exists(f"{USER_ID}/voiceprints/registry.json")

    def test_returns_empty_when_ok(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        created = verify_user_space(backend, USER_ID)
        assert created == []


class TestConversationDir:
    def test_create(self, backend: LocalStorageBackend) -> None:
        path = create_conversation_dir(backend, USER_ID, CONV_ID)
        assert backend.exists(path)
        assert "202512" in path


class TestWriteSrt:
    def test_write(self, backend: LocalStorageBackend) -> None:
        create_conversation_dir(backend, USER_ID, CONV_ID)
        srt = "1\n00:00:01,000 --> 00:00:02,000\n[spk_00] Hello\n"
        path = write_srt(backend, USER_ID, CONV_ID, srt)
        assert backend.read_text(path) == srt


class TestWriteMeta:
    def test_write_new(self, backend: LocalStorageBackend) -> None:
        create_conversation_dir(backend, USER_ID, CONV_ID)
        meta = {"conv_id": CONV_ID, "source": "test"}
        path = write_meta(backend, USER_ID, CONV_ID, meta)
        data = json.loads(backend.read_text(path))
        assert data["conv_id"] == CONV_ID
        assert data["version"] == 1

    def test_merge_update(self, backend: LocalStorageBackend) -> None:
        create_conversation_dir(backend, USER_ID, CONV_ID)
        write_meta(backend, USER_ID, CONV_ID, {"conv_id": CONV_ID, "source": "test"})
        # Update with new field — existing fields preserved
        write_meta(backend, USER_ID, CONV_ID, {"new_field": "value", "source": "overwrite"})
        path = f"{conv_dir_path(USER_ID, CONV_ID)}/meta.json"
        data = json.loads(backend.read_text(path))
        assert data["source"] == "test"  # Original preserved
        assert data["new_field"] == "value"  # New field added


class TestSpeakers:
    SRT_CONTENT = (
        "1\n00:00:01,000 --> 00:00:02,000\n[spk_00] Hello\n\n"
        "2\n00:00:03,000 --> 00:00:04,000\n[spk_01] Hi there\n\n"
        "3\n00:00:05,000 --> 00:00:06,000\n[spk_00] How are you?\n"
    )

    def test_parse_speakers(self) -> None:
        speakers = parse_speakers_from_srt(self.SRT_CONTENT)
        assert "spk_00" in speakers
        assert "spk_01" in speakers
        assert speakers["spk_00"]["name"] is None
        assert speakers["spk_00"]["voiceprint_id"] is None

    def test_write_speakers(self, backend: LocalStorageBackend) -> None:
        create_conversation_dir(backend, USER_ID, CONV_ID)
        speakers = parse_speakers_from_srt(self.SRT_CONTENT)
        path = write_speakers(backend, USER_ID, CONV_ID, speakers)
        data = json.loads(backend.read_text(path))
        assert data["version"] == 1
        assert "spk_00" in data["speakers"]

    def test_update_speaker(self, backend: LocalStorageBackend) -> None:
        create_conversation_dir(backend, USER_ID, CONV_ID)
        speakers = parse_speakers_from_srt(self.SRT_CONTENT)
        write_speakers(backend, USER_ID, CONV_ID, speakers)
        update_speaker(backend, USER_ID, CONV_ID, "spk_00", name="Alice", voiceprint_id="vp_001")
        path = f"{conv_dir_path(USER_ID, CONV_ID)}/speakers.json"
        data = json.loads(backend.read_text(path))
        assert data["speakers"]["spk_00"]["name"] == "Alice"
        assert data["speakers"]["spk_00"]["voiceprint_id"] == "vp_001"


class TestSummaryAndContext:
    def test_write_summary(self, backend: LocalStorageBackend) -> None:
        create_conversation_dir(backend, USER_ID, CONV_ID)
        path = write_summary(backend, USER_ID, CONV_ID, "# Summary\nKey points...")
        assert "Summary" in backend.read_text(path)

    def test_write_session_context(self, backend: LocalStorageBackend) -> None:
        create_conversation_dir(backend, USER_ID, CONV_ID)
        path = write_session_context(backend, USER_ID, CONV_ID, "# Context\nSpeakers...")
        assert "Context" in backend.read_text(path)


class TestAgentResult:
    def test_write_agent_result(self, backend: LocalStorageBackend) -> None:
        create_conversation_dir(backend, USER_ID, CONV_ID)
        path1 = write_agent_result(backend, USER_ID, CONV_ID, "todo", "- Buy milk")
        path2 = write_agent_result(backend, USER_ID, CONV_ID, "todo", "- Call Bob")
        assert "todo_001.md" in path1
        assert "todo_002.md" in path2

    def test_different_agents(self, backend: LocalStorageBackend) -> None:
        create_conversation_dir(backend, USER_ID, CONV_ID)
        path1 = write_agent_result(backend, USER_ID, CONV_ID, "todo", "content")
        path2 = write_agent_result(backend, USER_ID, CONV_ID, "email", "content")
        assert "todo_001" in path1
        assert "email_001" in path2


class TestVoiceprintRegistry:
    def test_read_empty(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        registry = read_voiceprint_registry(backend, USER_ID)
        assert registry["voiceprints"] == []

    def test_register(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        register_voiceprint(backend, USER_ID, "vp_001", name="Alice")
        registry = read_voiceprint_registry(backend, USER_ID)
        assert len(registry["voiceprints"]) == 1
        assert registry["voiceprints"][0]["voiceprint_id"] == "vp_001"
        assert registry["voiceprints"][0]["name"] == "Alice"

    def test_update_name(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        register_voiceprint(backend, USER_ID, "vp_001")
        result = update_voiceprint_name(backend, USER_ID, "vp_001", "Bob")
        assert result is True
        registry = read_voiceprint_registry(backend, USER_ID)
        assert registry["voiceprints"][0]["name"] == "Bob"

    def test_update_name_not_found(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        result = update_voiceprint_name(backend, USER_ID, "vp_999", "Nobody")
        assert result is False


AUDIO_BASE_NAME = "20260211_100000"


class TestParseAudioBaseName:
    def test_basic(self) -> None:
        result = parse_audio_base_name("20260211_100000")
        assert result == {"date": "20260211", "time": "100000", "year": "2026", "month": "202602"}

    def test_invalid(self) -> None:
        assert parse_audio_base_name("invalid") is None
        assert parse_audio_base_name("2026_100000") is None
        assert parse_audio_base_name("") is None
        assert parse_audio_base_name("20260211_100000_01") is None  # segment suffix not part of baseName


class TestAudioDirPath:
    def test_basic(self) -> None:
        path = audio_dir_path(USER_ID, AUDIO_BASE_NAME)
        assert path == f"{USER_ID}/audio/2026/0211"

    def test_invalid_raises(self) -> None:
        with pytest.raises(ValueError):
            audio_dir_path(USER_ID, "bad_name")


class TestAudioFilePath:
    def test_main_file(self) -> None:
        path = audio_file_path(USER_ID, AUDIO_BASE_NAME, 0)
        assert path == f"{USER_ID}/audio/2026/0211/20260211_100000.aac"

    def test_segment_file(self) -> None:
        path = audio_file_path(USER_ID, AUDIO_BASE_NAME, 1)
        assert path == f"{USER_ID}/audio/2026/0211/20260211_100000_01.aac"

        path2 = audio_file_path(USER_ID, AUDIO_BASE_NAME, 12)
        assert path2 == f"{USER_ID}/audio/2026/0211/20260211_100000_12.aac"


class TestAudioMetadataPath:
    def test_basic(self) -> None:
        path = audio_metadata_path(USER_ID, AUDIO_BASE_NAME)
        assert path == f"{USER_ID}/audio/2026/0211/20260211_100000.json"


class TestAudioDirPathBoundary:
    def test_year_end(self) -> None:
        """Dec 31 should be in YYYY/1231."""
        path = audio_dir_path(USER_ID, "20251231_235959")
        assert path == f"{USER_ID}/audio/2025/1231"

    def test_year_start(self) -> None:
        """Jan 1 should be in YYYY/0101."""
        path = audio_dir_path(USER_ID, "20260101_000000")
        assert path == f"{USER_ID}/audio/2026/0101"

    def test_month_boundary(self) -> None:
        """Last day of Jan and first day of Feb should be in different MMDD dirs."""
        path_jan = audio_dir_path(USER_ID, "20260131_120000")
        path_feb = audio_dir_path(USER_ID, "20260201_120000")
        assert path_jan == f"{USER_ID}/audio/2026/0131"
        assert path_feb == f"{USER_ID}/audio/2026/0201"

    def test_same_day_different_times(self) -> None:
        """Multiple recordings on the same day should be in the same directory."""
        path1 = audio_dir_path(USER_ID, "20260211_090000")
        path2 = audio_dir_path(USER_ID, "20260211_180000")
        assert path1 == path2


class TestAudioBaseNameValidation:
    def test_invalid_format_raises(self) -> None:
        """Invalid baseName formats should raise ValueError."""
        with pytest.raises(ValueError, match="Invalid audio baseName format"):
            audio_dir_path(USER_ID, "2026129_143000")  # Missing leading zero in month
        
        with pytest.raises(ValueError, match="Invalid audio baseName format"):
            audio_dir_path(USER_ID, "20260211")  # Missing time part
        
        with pytest.raises(ValueError, match="Invalid audio baseName format"):
            audio_file_path(USER_ID, "invalid_name", 0)
        
        with pytest.raises(ValueError, match="Invalid audio baseName format"):
            audio_metadata_path(USER_ID, "20260211_100000_01")  # Segment suffix not allowed


class TestAudioMetadata:
    def test_write_and_read(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        metadata = {
            "schemaVersion": 1,
            "sessionId": AUDIO_BASE_NAME,
            "sessionStartTime": "2026-02-11T10:00:00Z",
            "segments": [
                {
                    "segmentIndex": 0,
                    "fileName": "20260211_100000.aac",
                    "createdAt": "2026-02-11T10:00:00Z",
                    "duration": 1800,
                    "fileSize": 1024,
                    "status": "completed",
                }
            ],
        }
        path = write_audio_metadata(backend, USER_ID, AUDIO_BASE_NAME, metadata)
        assert "audio/2026/0211/20260211_100000.json" in path

        result = read_audio_metadata(backend, USER_ID, AUDIO_BASE_NAME)
        assert result is not None
        assert result["sessionId"] == AUDIO_BASE_NAME
        assert len(result["segments"]) == 1

    def test_read_nonexistent(self, backend: LocalStorageBackend) -> None:
        init_user_space(backend, USER_ID)
        result = read_audio_metadata(backend, USER_ID, "20260101_000000")
        assert result is None


class TestAudioMetadataLegacyFallback:
    """Regression tests for legacy path (audio/YYYYMM/) fallback during migration."""

    LEGACY_META = {
        "schemaVersion": 1,
        "sessionId": AUDIO_BASE_NAME,
        "sessionStartTime": "2026-02-11T10:00:00Z",
        "segments": [
            {
                "segmentIndex": 0,
                "fileName": "20260211_100000.aac",
                "duration": 900,
                "status": "completed",
            }
        ],
    }

    def _write_legacy(self, backend: LocalStorageBackend, base_name: str, meta: dict) -> str:
        """Write metadata to the legacy path (audio/YYYYMM/{base}.json)."""
        legacy_path = _legacy_audio_metadata_path(USER_ID, base_name)
        backend.makedirs("/".join(legacy_path.split("/")[:-1]))
        backend.write_text(legacy_path, json.dumps(meta, indent=2, ensure_ascii=False))
        return legacy_path

    def test_legacy_path_format(self) -> None:
        path = _legacy_audio_metadata_path(USER_ID, AUDIO_BASE_NAME)
        assert path == f"{USER_ID}/audio/202602/20260211_100000.json"

    def test_read_falls_back_to_legacy(self, backend: LocalStorageBackend) -> None:
        """read_audio_metadata should find metadata at legacy path."""
        init_user_space(backend, USER_ID)
        self._write_legacy(backend, AUDIO_BASE_NAME, self.LEGACY_META)

        # New path should NOT exist
        new_path = audio_metadata_path(USER_ID, AUDIO_BASE_NAME)
        assert not backend.exists(new_path)

        # read_audio_metadata should still find it via legacy fallback
        result = read_audio_metadata(backend, USER_ID, AUDIO_BASE_NAME)
        assert result is not None
        assert result["sessionId"] == AUDIO_BASE_NAME
        assert len(result["segments"]) == 1

    def test_new_path_takes_precedence(self, backend: LocalStorageBackend) -> None:
        """When both paths exist, new path wins."""
        init_user_space(backend, USER_ID)
        self._write_legacy(backend, AUDIO_BASE_NAME, self.LEGACY_META)

        new_meta = {**self.LEGACY_META, "segments": self.LEGACY_META["segments"] + [
            {"segmentIndex": 1, "fileName": "20260211_100000_01.aac", "duration": 600, "status": "completed"}
        ]}
        write_audio_metadata(backend, USER_ID, AUDIO_BASE_NAME, new_meta)

        result = read_audio_metadata(backend, USER_ID, AUDIO_BASE_NAME)
        assert result is not None
        assert len(result["segments"]) == 2  # new path has 2 segments

    def test_update_locked_migrates_from_legacy(self, backend: LocalStorageBackend) -> None:
        """update_audio_metadata_locked should read legacy data and write to new path."""
        init_user_space(backend, USER_ID)
        self._write_legacy(backend, AUDIO_BASE_NAME, self.LEGACY_META)

        def add_segment(existing):
            assert existing is not None, "Should have read legacy metadata"
            existing["segments"].append({
                "segmentIndex": 1,
                "fileName": "20260211_100000_01.aac",
                "duration": 600,
                "status": "completed",
            })
            return existing

        new_path = update_audio_metadata_locked(backend, USER_ID, AUDIO_BASE_NAME, add_segment)
        assert "audio/2026/0211/" in new_path  # written to new path

        # Verify new path has merged data
        result = read_audio_metadata(backend, USER_ID, AUDIO_BASE_NAME)
        assert result is not None
        assert len(result["segments"]) == 2

    def test_cross_migration_session_integrity(self, backend: LocalStorageBackend) -> None:
        """Simulate a session that started on old code (legacy path) and continues
        uploading segments after upgrade (new path). All segments must be preserved."""
        init_user_space(backend, USER_ID)

        # Phase 1: old code wrote segment 0 to legacy path
        legacy_meta = {
            "schemaVersion": 1,
            "sessionId": AUDIO_BASE_NAME,
            "sessionStartTime": "2026-02-11T10:00:00Z",
            "segments": [
                {"segmentIndex": 0, "fileName": "20260211_100000.aac", "duration": 900, "status": "completed"}
            ],
        }
        self._write_legacy(backend, AUDIO_BASE_NAME, legacy_meta)

        # Phase 2: new code uploads segment 1 via update_audio_metadata_locked
        def add_seg1(existing):
            existing["segments"].append(
                {"segmentIndex": 1, "fileName": "20260211_100000_01.aac", "duration": 600, "status": "completed"}
            )
            return existing

        update_audio_metadata_locked(backend, USER_ID, AUDIO_BASE_NAME, add_seg1)

        # Phase 3: new code uploads segment 2
        def add_seg2(existing):
            existing["segments"].append(
                {"segmentIndex": 2, "fileName": "20260211_100000_02.aac", "duration": 300, "status": "completed"}
            )
            return existing

        update_audio_metadata_locked(backend, USER_ID, AUDIO_BASE_NAME, add_seg2)

        # All 3 segments must be present
        result = read_audio_metadata(backend, USER_ID, AUDIO_BASE_NAME)
        assert result is not None
        assert len(result["segments"]) == 3
        indices = [s["segmentIndex"] for s in result["segments"]]
        assert indices == [0, 1, 2]
