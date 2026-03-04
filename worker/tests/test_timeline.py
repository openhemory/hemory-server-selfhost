"""Tests for Worker timeline enhancement integration."""

from __future__ import annotations

import pytest
from unittest.mock import AsyncMock, patch

from hemory_worker.pipeline.timeline import (
    extract_enhancement_data,
    submit_timeline_enhancement,
)


SAMPLE_SRT = """1
00:00:00,000 --> 00:00:05,000
[spk_00] Hello, how are you?

2
00:00:06,000 --> 00:00:10,000
[spk_01] I'm fine, thanks.

3
00:00:12,000 --> 00:00:18,000
[spk_00] Great, let's get started.
"""


class TestExtractEnhancementData:
    def test_basic_extraction(self) -> None:
        data = extract_enhancement_data(SAMPLE_SRT)
        assert data["effective_duration_ms"] == 15000  # 5000 + 4000 + 6000
        assert 0.16 < data["silence_ratio"] < 0.17
        assert data["speaker_count"] == 2
        assert data["speakers"] == ["spk_00", "spk_01"]

    def test_empty_srt(self) -> None:
        data = extract_enhancement_data("")
        assert data["effective_duration_ms"] == 0
        assert data["silence_ratio"] == 0.0
        assert data["speaker_count"] == 0
        assert data["speakers"] == []

    def test_single_speaker(self) -> None:
        srt = """1
00:00:00,000 --> 00:00:10,000
[spk_00] Hello world
"""
        data = extract_enhancement_data(srt)
        assert data["effective_duration_ms"] == 10000
        assert data["silence_ratio"] == 0.0
        assert data["speaker_count"] == 1
        assert data["speakers"] == ["spk_00"]

    def test_no_speakers(self) -> None:
        srt = """1
00:00:00,000 --> 00:00:05,000
Hello world
"""
        data = extract_enhancement_data(srt)
        assert data["effective_duration_ms"] == 5000
        assert data["speaker_count"] == 0


class TestSubmitTimelineEnhancement:
    @pytest.mark.asyncio
    async def test_successful_submission(self) -> None:
        mock_resp = AsyncMock()
        mock_resp.status_code = 200
        mock_resp.text = '{"message": "ok"}'

        with patch("hemory_worker.pipeline.timeline.httpx.AsyncClient") as mock_cls:
            mock_client = AsyncMock()
            mock_client.post = AsyncMock(return_value=mock_resp)
            mock_client.__aenter__ = AsyncMock(return_value=mock_client)
            mock_client.__aexit__ = AsyncMock(return_value=False)
            mock_cls.return_value = mock_client

            result = await submit_timeline_enhancement(
                vault_url="http://localhost:8034",
                headers={"X-Ingest-Secret": "test"},
                user_id="user_abc",
                base_name="20260222_143000",
                conv_id="conv_20260222_143000",
                srt_content=SAMPLE_SRT,
            )
            assert result is True
            mock_client.post.assert_called_once()
            assert mock_cls.call_args is not None
            assert mock_cls.call_args.kwargs["trust_env"] is False

    @pytest.mark.asyncio
    async def test_404_not_found(self) -> None:
        mock_resp = AsyncMock()
        mock_resp.status_code = 404
        mock_resp.text = '{"detail": "not found"}'

        with patch("hemory_worker.pipeline.timeline.httpx.AsyncClient") as mock_cls:
            mock_client = AsyncMock()
            mock_client.post = AsyncMock(return_value=mock_resp)
            mock_client.__aenter__ = AsyncMock(return_value=mock_client)
            mock_client.__aexit__ = AsyncMock(return_value=False)
            mock_cls.return_value = mock_client

            result = await submit_timeline_enhancement(
                vault_url="http://localhost:8034",
                headers={},
                user_id="user_abc",
                base_name="20260222_143000",
                conv_id="conv_20260222_143000",
                srt_content=SAMPLE_SRT,
            )
            assert result is False

    @pytest.mark.asyncio
    async def test_network_error_does_not_raise(self) -> None:
        with patch("hemory_worker.pipeline.timeline.httpx.AsyncClient") as mock_cls:
            mock_client = AsyncMock()
            mock_client.post = AsyncMock(side_effect=Exception("Connection refused"))
            mock_client.__aenter__ = AsyncMock(return_value=mock_client)
            mock_client.__aexit__ = AsyncMock(return_value=False)
            mock_cls.return_value = mock_client

            result = await submit_timeline_enhancement(
                vault_url="http://localhost:8034",
                headers={},
                user_id="user_abc",
                base_name="20260222_143000",
                conv_id="conv_20260222_143000",
                srt_content=SAMPLE_SRT,
            )
            assert result is False
