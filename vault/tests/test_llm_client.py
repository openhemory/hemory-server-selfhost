"""Tests for PiBridgeClient — mock pi-bridge HTTP responses."""

import json
import pytest
import httpx

from hemory_vault.llm.client import PiBridgeClient
from hemory_vault.llm.models import (
    LLMResponse,
    LLMTimeoutError,
    LLMUnavailableError,
)


@pytest.fixture
def mock_transport():
    """Create a mock transport for httpx."""
    return httpx.MockTransport(_default_handler)


def _default_handler(request: httpx.Request) -> httpx.Response:
    path = request.url.path

    if path == "/health":
        return httpx.Response(200, json={"status": "ok", "providers": ["openrouter"]})

    if path == "/v1/complete":
        body = json.loads(request.content)
        return httpx.Response(200, json={
            "content": f"Response to: {body['messages'][0]['content'][:20]}",
            "model": body.get("model", "test-model"),
            "provider": body.get("provider", "test"),
            "usage": {"prompt_tokens": 10, "completion_tokens": 5, "total_tokens": 15},
            "finish_reason": "stop",
        })

    if path == "/v1/agent/run":
        body = json.loads(request.content)
        return httpx.Response(200, json={
            "status": "completed",
            "output": f"Agent result for: {body.get('input', '')[:20]}",
            "steps": [{"iteration": 0, "tool_calls": [], "usage": {}}],
            "total_usage": {"prompt_tokens": 20, "completion_tokens": 10, "total_tokens": 30},
        })

    if path == "/v1/models":
        return httpx.Response(200, json={
            "providers": [{"name": "openrouter", "default_model": "test-model"}],
        })

    return httpx.Response(404, json={"error": "Not found"})


@pytest.fixture
def client(mock_transport):
    c = PiBridgeClient("http://test:3100")
    c._client = httpx.AsyncClient(transport=mock_transport, base_url="http://test:3100")
    return c


class TestHealthCheck:
    @pytest.mark.asyncio
    async def test_health_ok(self, client):
        assert await client.health_check() is True

    @pytest.mark.asyncio
    async def test_health_fail(self):
        def fail_handler(req):
            raise httpx.ConnectError("refused")
        c = PiBridgeClient("http://bad:3100")
        c._client = httpx.AsyncClient(
            transport=httpx.MockTransport(lambda r: (_ for _ in ()).throw(httpx.ConnectError("refused"))),
            base_url="http://bad:3100",
        )
        assert await c.health_check() is False


class TestComplete:
    @pytest.mark.asyncio
    async def test_complete_basic(self, client):
        result = await client.complete(
            messages=[{"role": "user", "content": "Hello world"}],
            system_prompt="You are helpful",
        )
        assert isinstance(result, LLMResponse)
        assert "Hello world" in result.content
        assert result.usage.total_tokens == 15

    @pytest.mark.asyncio
    async def test_complete_with_provider(self, client):
        result = await client.complete(
            messages=[{"role": "user", "content": "test"}],
            provider="openrouter",
            model="claude-3.5-sonnet",
        )
        assert result.model == "claude-3.5-sonnet"

    @pytest.mark.asyncio
    async def test_complete_with_prompt_id(self, client):
        result = await client.complete(
            messages=[{"role": "user", "content": "test"}],
            prompt_id="summarize",
        )
        assert result.content


class TestAgentRun:
    @pytest.mark.asyncio
    async def test_agent_run_basic(self, client):
        result = await client.agent_run(
            input_text="Analyze this text",
            system_prompt="You are an analyst",
        )
        assert result.status == "completed"
        assert "Analyze this text" in result.output
        assert len(result.steps) == 1
        assert result.total_usage.total_tokens == 30


class TestStream:
    @pytest.mark.asyncio
    async def test_stream_basic(self):
        """Test SSE stream parsing."""
        sse_data = (
            b"data: {\"delta\": \"Hello\", \"type\": \"text_delta\"}\n\n"
            b"data: {\"delta\": \" world\", \"type\": \"text_delta\"}\n\n"
            b"data: {\"type\": \"done\"}\n\n"
        )

        def stream_handler(req: httpx.Request) -> httpx.Response:
            if req.url.path == "/v1/stream":
                return httpx.Response(
                    200,
                    content=sse_data,
                    headers={"content-type": "text/event-stream"},
                )
            if req.url.path == "/health":
                return httpx.Response(200, json={"status": "ok"})
            return httpx.Response(404)

        c = PiBridgeClient("http://test:3100")
        c._client = httpx.AsyncClient(
            transport=httpx.MockTransport(stream_handler),
            base_url="http://test:3100",
        )

        chunks = []
        async for chunk in c.stream(
            messages=[{"role": "user", "content": "hi"}],
            system_prompt="test",
        ):
            chunks.append(chunk)

        assert chunks == ["Hello", " world"]


class TestErrorHandling:
    @pytest.mark.asyncio
    async def test_unavailable_error(self):
        def error_handler(req):
            return httpx.Response(422, json={"error": "Provider not configured"})

        c = PiBridgeClient("http://test:3100")
        c._client = httpx.AsyncClient(
            transport=httpx.MockTransport(error_handler),
            base_url="http://test:3100",
        )
        with pytest.raises(LLMUnavailableError, match="config error"):
            await c.complete(messages=[{"role": "user", "content": "test"}])

    @pytest.mark.asyncio
    async def test_server_error(self):
        def error_handler(req):
            return httpx.Response(502, json={"error": "All providers failed"})

        c = PiBridgeClient("http://test:3100")
        c._client = httpx.AsyncClient(
            transport=httpx.MockTransport(error_handler),
            base_url="http://test:3100",
        )
        with pytest.raises(LLMUnavailableError, match="502"):
            await c.complete(messages=[{"role": "user", "content": "test"}])
