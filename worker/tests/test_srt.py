"""Tests for SRT generation and merging."""

from pathlib import Path

import pytest

from hemory_worker.pipeline.asr import ASRSegment
from hemory_worker.pipeline.srt import (
    format_srt_time,
    merge_srts,
    parse_srt,
    per_file_srt_name,
    write_srt,
)


class TestFormatSrtTime:
    def test_zero(self):
        assert format_srt_time(0) == "00:00:00,000"

    def test_milliseconds_only(self):
        assert format_srt_time(500) == "00:00:00,500"

    def test_seconds(self):
        assert format_srt_time(5000) == "00:00:05,000"

    def test_minutes(self):
        assert format_srt_time(125000) == "00:02:05,000"

    def test_hours(self):
        assert format_srt_time(3661500) == "01:01:01,500"

    def test_negative_clamps_to_zero(self):
        assert format_srt_time(-100) == "00:00:00,000"


class TestPerFileSrtName:
    def test_index_zero(self):
        assert per_file_srt_name("20260228_185037", 0) == "20260228_185037_00.srt"

    def test_index_one(self):
        assert per_file_srt_name("20260228_185037", 1) == "20260228_185037_01.srt"

    def test_index_twelve(self):
        assert per_file_srt_name("session", 12) == "session_12.srt"


class TestWriteAndParseSrt:
    def test_roundtrip(self, tmp_path):
        segments = [
            ASRSegment(text="Hello world", start_ms=0, end_ms=3000),
            ASRSegment(text="Second line", start_ms=5000, end_ms=8500),
        ]
        srt_path = tmp_path / "test.srt"
        write_srt(segments, srt_path)

        parsed = parse_srt(srt_path)
        assert len(parsed) == 2
        assert parsed[0].text == "Hello world"
        assert parsed[0].start_ms == 0
        assert parsed[0].end_ms == 3000
        assert parsed[1].text == "Second line"
        assert parsed[1].start_ms == 5000
        assert parsed[1].end_ms == 8500

    def test_empty_segments(self, tmp_path):
        srt_path = tmp_path / "empty.srt"
        write_srt([], srt_path)
        parsed = parse_srt(srt_path)
        assert parsed == []

    def test_utf8_content(self, tmp_path):
        segments = [ASRSegment(text="你好世界", start_ms=0, end_ms=2000)]
        srt_path = tmp_path / "chinese.srt"
        write_srt(segments, srt_path)
        parsed = parse_srt(srt_path)
        assert parsed[0].text == "你好世界"


class TestMergeSrts:
    def test_merge_two_segments(self, tmp_path):
        seg0 = [ASRSegment(text="First", start_ms=0, end_ms=3000)]
        seg1 = [ASRSegment(text="Second", start_ms=0, end_ms=2000)]

        srt0 = tmp_path / "s_00.srt"
        srt1 = tmp_path / "s_01.srt"
        write_srt(seg0, srt0)
        write_srt(seg1, srt1)

        merged = tmp_path / "merged.srt"
        merge_srts([srt0, srt1], [30.0, 30.0], merged)

        parsed = parse_srt(merged)
        assert len(parsed) == 2
        assert parsed[0].text == "First"
        assert parsed[0].start_ms == 0
        assert parsed[1].text == "Second"
        assert parsed[1].start_ms == 30000  # offset by first segment's duration

    def test_merge_with_missing_file(self, tmp_path):
        seg0 = [ASRSegment(text="Only", start_ms=0, end_ms=1000)]
        srt0 = tmp_path / "s_00.srt"
        write_srt(seg0, srt0)

        missing = tmp_path / "s_01.srt"
        merged = tmp_path / "merged.srt"
        merge_srts([srt0, missing], [30.0, 30.0], merged)

        parsed = parse_srt(merged)
        assert len(parsed) == 1
        assert parsed[0].text == "Only"
