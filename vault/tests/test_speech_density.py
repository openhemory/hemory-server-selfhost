"""Tests for speech density computation."""

import json
import pytest

from hemory_vault.timeline.density import (
    BUCKET_MINUTES,
    compute_speech_density,
    count_effective_chars,
    load_or_compute_density,
)


# ── count_effective_chars ──

class TestCountEffectiveChars:
    def test_pure_chinese(self):
        assert count_effective_chars("你好世界") == 4

    def test_pure_english(self):
        assert count_effective_chars("hello world") == 2

    def test_mixed(self):
        # "你好 hello 世界" → 你(1) 好(1) hello(1) 世(1) 界(1) = 5
        assert count_effective_chars("你好 hello 世界") == 5

    def test_punctuation_ignored(self):
        assert count_effective_chars("你好！世界。") == 4
        assert count_effective_chars("hello, world!") == 2

    def test_empty(self):
        assert count_effective_chars("") == 0
        assert count_effective_chars("   ") == 0

    def test_only_punctuation(self):
        assert count_effective_chars("，。！？") == 0

    def test_numbers(self):
        # "123 abc" → 2 tokens
        assert count_effective_chars("123 abc") == 2

    def test_mixed_with_punctuation(self):
        # "你好, hello! 世界..." → 你(1) 好(1) hello(1) 世(1) 界(1) = 5
        assert count_effective_chars("你好, hello! 世界...") == 5

    def test_english_single_word(self):
        assert count_effective_chars("hello") == 1

    def test_speaker_label_not_counted(self):
        # Speaker labels like [spk_00] should be stripped before calling this
        # but if passed raw text without label, ensure normal counting
        assert count_effective_chars("How are you doing today") == 5


# ── compute_speech_density ──

class TestComputeSpeechDensity:
    def test_basic(self):
        srt = (
            "1\n"
            "00:00:01,000 --> 00:00:03,000\n"
            "你好世界\n"
            "\n"
            "2\n"
            "00:05:01,000 --> 00:05:03,000\n"
            "hello world\n"
        )
        result = compute_speech_density(srt)
        assert result is not None
        assert result["bucket_size_minutes"] == BUCKET_MINUTES
        assert len(result["buckets"]) == 2
        # First bucket at minute 0 (00:00:01 -> bucket 0)
        assert result["buckets"][0]["minute"] == 0
        assert result["buckets"][0]["char_count"] == 4  # 你好世界
        # Second bucket at minute 5 (00:05:01 -> bucket 1)
        assert result["buckets"][1]["minute"] == 5
        assert result["buckets"][1]["char_count"] == 2  # hello world
        # Max is 4, so density of bucket 0 = 1.0
        assert result["max_char_count"] == 4
        assert result["buckets"][0]["density"] == 1.0
        assert result["buckets"][1]["density"] == 0.5

    def test_empty_srt(self):
        assert compute_speech_density("") is None
        assert compute_speech_density("   \n\n  ") is None

    def test_srt_with_speaker_labels(self):
        srt = (
            "1\n"
            "00:00:01,000 --> 00:00:03,000\n"
            "[spk_00] 你好世界\n"
        )
        result = compute_speech_density(srt)
        assert result is not None
        assert result["buckets"][0]["char_count"] == 4

    def test_same_bucket_aggregation(self):
        srt = (
            "1\n"
            "00:00:01,000 --> 00:00:02,000\n"
            "你好\n"
            "\n"
            "2\n"
            "00:00:03,000 --> 00:00:04,000\n"
            "世界\n"
        )
        result = compute_speech_density(srt)
        assert result is not None
        assert len(result["buckets"]) == 1
        assert result["buckets"][0]["char_count"] == 4  # aggregated

    def test_no_text_entries(self):
        srt = (
            "1\n"
            "00:00:01,000 --> 00:00:03,000\n"
            "  \n"
        )
        assert compute_speech_density(srt) is None

    def test_large_offset(self):
        # Entry at 10:30 -> bucket 126 -> minute 630
        srt = (
            "1\n"
            "10:30:00,000 --> 10:30:05,000\n"
            "hello world foo bar\n"
        )
        result = compute_speech_density(srt)
        assert result is not None
        assert result["buckets"][0]["minute"] == 630


# ── load_or_compute_density ──

class TestLoadOrComputeDensity:
    def test_no_srt_returns_none(self, tmp_path):
        from hemory_vault.shared.storage.local import LocalStorageBackend
        backend = LocalStorageBackend(tmp_path)
        result = load_or_compute_density(backend, "testuser", "2026-03-02")
        assert result is None

    def test_compute_and_cache(self, tmp_path):
        from hemory_vault.shared.storage.local import LocalStorageBackend
        backend = LocalStorageBackend(tmp_path)

        user_id = "testuser"
        date_str = "2026-03-02"

        # Create SRT file
        srt_dir = tmp_path / user_id / "timeline" / "2026"
        srt_dir.mkdir(parents=True)
        srt_file = srt_dir / "0302.srt"
        srt_file.write_text(
            "1\n00:00:01,000 --> 00:00:03,000\n你好世界\n",
            encoding="utf-8",
        )

        # Create timeline JSON with srt_generated_at
        timeline_file = srt_dir / "0302.json"
        timeline_file.write_text(json.dumps({
            "date": date_str,
            "version": 1,
            "updated_at": None,
            "segments": [],
            "srt_generated_at": "2026-03-02T10:00:00+00:00",
        }), encoding="utf-8")

        result = load_or_compute_density(backend, user_id, date_str)
        assert result is not None
        assert result["date"] == date_str
        assert result["max_char_count"] == 4
        assert len(result["buckets"]) == 1

        # Verify .density.json was created
        density_file = srt_dir / "0302.density.json"
        assert density_file.exists()

        # Verify density_generated_at was written
        timeline_data = json.loads(timeline_file.read_text())
        assert "density_generated_at" in timeline_data

    def test_cache_hit(self, tmp_path):
        from hemory_vault.shared.storage.local import LocalStorageBackend
        backend = LocalStorageBackend(tmp_path)

        user_id = "testuser"
        date_str = "2026-03-02"

        srt_dir = tmp_path / user_id / "timeline" / "2026"
        srt_dir.mkdir(parents=True)

        # Create SRT
        (srt_dir / "0302.srt").write_text(
            "1\n00:00:01,000 --> 00:00:03,000\n你好世界\n",
            encoding="utf-8",
        )

        # Create pre-existing density cache
        cached = {"bucket_size_minutes": 5, "max_char_count": 99, "buckets": []}
        (srt_dir / "0302.density.json").write_text(json.dumps(cached), encoding="utf-8")

        # Timeline with density_generated_at >= srt_generated_at
        (srt_dir / "0302.json").write_text(json.dumps({
            "date": date_str, "version": 1, "updated_at": None, "segments": [],
            "srt_generated_at": "2026-03-02T10:00:00+00:00",
            "density_generated_at": "2026-03-02T11:00:00+00:00",
        }), encoding="utf-8")

        result = load_or_compute_density(backend, user_id, date_str)
        assert result is not None
        # Should return cached value, not recomputed
        assert result["max_char_count"] == 99

    def test_cache_invalidated(self, tmp_path):
        from hemory_vault.shared.storage.local import LocalStorageBackend
        backend = LocalStorageBackend(tmp_path)

        user_id = "testuser"
        date_str = "2026-03-02"

        srt_dir = tmp_path / user_id / "timeline" / "2026"
        srt_dir.mkdir(parents=True)

        (srt_dir / "0302.srt").write_text(
            "1\n00:00:01,000 --> 00:00:03,000\n你好世界\n",
            encoding="utf-8",
        )

        # Stale cache
        cached = {"bucket_size_minutes": 5, "max_char_count": 99, "buckets": []}
        (srt_dir / "0302.density.json").write_text(json.dumps(cached), encoding="utf-8")

        # srt_generated_at > density_generated_at → cache invalid
        (srt_dir / "0302.json").write_text(json.dumps({
            "date": date_str, "version": 1, "updated_at": None, "segments": [],
            "srt_generated_at": "2026-03-02T12:00:00+00:00",
            "density_generated_at": "2026-03-02T10:00:00+00:00",
        }), encoding="utf-8")

        result = load_or_compute_density(backend, user_id, date_str)
        assert result is not None
        # Recomputed, not cached value
        assert result["max_char_count"] == 4
