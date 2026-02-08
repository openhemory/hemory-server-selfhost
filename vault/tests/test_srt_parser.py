"""Tests for SRT parser."""

from __future__ import annotations

import pytest

from hemory_vault.core_data.srt_parser import (
    ms_to_timestamp,
    parse_srt,
    parse_uri,
    timestamp_to_ms,
)


class TestTimestampConversion:
    def test_timestamp_to_ms(self) -> None:
        assert timestamp_to_ms("00:00:01,500") == 1500
        assert timestamp_to_ms("00:01:23,456") == 83456
        assert timestamp_to_ms("01:30:45,789") == 5445789

    def test_timestamp_to_ms_with_dot(self) -> None:
        assert timestamp_to_ms("00:00:01.500") == 1500

    def test_timestamp_to_ms_invalid(self) -> None:
        with pytest.raises(ValueError):
            timestamp_to_ms("invalid")

    def test_ms_to_timestamp(self) -> None:
        assert ms_to_timestamp(1500) == "00:00:01,500"
        assert ms_to_timestamp(83456) == "00:01:23,456"
        assert ms_to_timestamp(5445789) == "01:30:45,789"

    def test_roundtrip(self) -> None:
        original = "01:23:45,678"
        ms = timestamp_to_ms(original)
        back = ms_to_timestamp(ms)
        assert back == original


class TestParseSrt:
    SIMPLE_SRT = """1
00:00:01,000 --> 00:00:02,500
[spk_00] Hello world

2
00:00:03,000 --> 00:00:05,000
[spk_01] How are you?

3
00:00:06,000 --> 00:00:08,000
I'm doing well, thanks!
"""

    def test_basic_parse(self) -> None:
        utterances = parse_srt(self.SIMPLE_SRT)
        assert len(utterances) == 3

        assert utterances[0]["seq"] == 1
        assert utterances[0]["start_ms"] == 1000
        assert utterances[0]["end_ms"] == 2500
        assert utterances[0]["speaker_label"] == "spk_00"
        assert utterances[0]["text"] == "Hello world"

        assert utterances[1]["seq"] == 2
        assert utterances[1]["speaker_label"] == "spk_01"
        assert utterances[1]["text"] == "How are you?"

        assert utterances[2]["seq"] == 3
        assert utterances[2]["speaker_label"] is None
        assert utterances[2]["text"] == "I'm doing well, thanks!"

    def test_multiline_text(self) -> None:
        srt = """1
00:00:01,000 --> 00:00:02,000
[spk_00] This is a long sentence
that spans multiple lines
in the SRT file.
"""
        utterances = parse_srt(srt)
        assert len(utterances) == 1
        assert "long sentence that spans multiple lines" in utterances[0]["text"]

    def test_empty_input(self) -> None:
        assert parse_srt("") == []
        assert parse_srt("\n\n\n") == []

    def test_malformed_blocks_skipped(self) -> None:
        srt = """1
00:00:01,000 --> 00:00:02,000
[spk_00] Valid

not_a_number
00:00:03,000 --> 00:00:04,000
[spk_01] Invalid sequence

3
00:00:05,000 --> 00:00:06,000
[spk_00] Another valid
"""
        utterances = parse_srt(srt)
        assert len(utterances) == 2
        assert utterances[0]["seq"] == 1
        assert utterances[1]["seq"] == 3

    def test_speaker_label_extraction(self) -> None:
        srt = """1
00:00:01,000 --> 00:00:02,000
[spk_00] Text after label

2
00:00:03,000 --> 00:00:04,000
[spk_123] Multi-digit label

3
00:00:05,000 --> 00:00:06,000
No label here
"""
        utterances = parse_srt(srt)
        assert utterances[0]["speaker_label"] == "spk_00"
        assert utterances[1]["speaker_label"] == "spk_123"
        assert utterances[2]["speaker_label"] is None

    def test_sorted_by_sequence(self) -> None:
        srt = """3
00:00:05,000 --> 00:00:06,000
Third

1
00:00:01,000 --> 00:00:02,000
First

2
00:00:03,000 --> 00:00:04,000
Second
"""
        utterances = parse_srt(srt)
        assert [u["seq"] for u in utterances] == [1, 2, 3]


class TestParseUri:
    def test_conv_id_only(self) -> None:
        conv_id, seq = parse_uri("conv_20251203_140000")
        assert conv_id == "conv_20251203_140000"
        assert seq is None

    def test_with_sequence(self) -> None:
        conv_id, seq = parse_uri("conv_20251203_140000#42")
        assert conv_id == "conv_20251203_140000"
        assert seq == 42

    def test_with_suffix(self) -> None:
        conv_id, seq = parse_uri("conv_20251203_140000_01#5")
        assert conv_id == "conv_20251203_140000_01"
        assert seq == 5

    def test_invalid_sequence(self) -> None:
        with pytest.raises(ValueError):
            parse_uri("conv_20251203_140000#not_a_number")
