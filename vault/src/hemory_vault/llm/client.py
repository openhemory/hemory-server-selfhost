"""PiBridgeClient — async HTTP client for pi-bridge LLM microservice."""

from __future__ import annotations

import logging
from typing import Any, AsyncIterator

import httpx

from hemory_vault.llm.models import (
    AgentResult,
    AgentStep,
    ImageResult,
    LLMResponse,
    LLMTimeoutError,
    LLMUnavailableError,
    LLMUsage,
)

logger = logging.getLogger(__name__)

_DEFAULT_TIMEOUT = 300.0  # 5 minutes — LLM calls can be slow


class PiBridgeClient:
    """Unified LLM/Agent client that delegates to pi-bridge HTTP service."""

    def __init__(self, base_url: str = "http://localhost:3100") -> None:
        self._base_url = base_url.rstrip("/")
        self._client = httpx.AsyncClient(
            base_url=self._base_url,
            timeout=httpx.Timeout(_DEFAULT_TIMEOUT, connect=10.0),
        )

    async def close(self) -> None:
        await self._client.aclose()

    async def health_check(self) -> bool:
        try:
            resp = await self._client.get("/health", timeout=5.0)
            return resp.status_code == 200
        except (httpx.ConnectError, httpx.TimeoutException):
            return False

    async def complete(
        self,
        messages: list[dict[str, str]],
        *,
        system_prompt: str | None = None,
        prompt_id: str | None = None,
        provider: str | None = None,
        model: str | None = None,
        model_tier: str | None = None,
        temperature: float | None = None,
        max_tokens: int | None = None,
    ) -> LLMResponse:
        payload: dict[str, Any] = {"messages": messages}
        if system_prompt:
            payload["system_prompt"] = system_prompt
        if prompt_id:
            payload["prompt_id"] = prompt_id
        if provider:
            payload["provider"] = provider
        if model:
            payload["model"] = model
        if model_tier:
            payload["model_tier"] = model_tier
        if temperature is not None:
            payload["temperature"] = temperature
        if max_tokens is not None:
            payload["max_tokens"] = max_tokens

        data = await self._post("/v1/complete", payload)
        usage = data.get("usage", {})
        return LLMResponse(
            content=data.get("content", ""),
            model=data.get("model", ""),
            provider=data.get("provider", ""),
            usage=LLMUsage(
                prompt_tokens=usage.get("prompt_tokens", 0),
                completion_tokens=usage.get("completion_tokens", 0),
                total_tokens=usage.get("total_tokens", 0),
            ),
            finish_reason=data.get("finish_reason", "stop"),
        )

    async def stream(
        self,
        messages: list[dict[str, str]],
        *,
        system_prompt: str | None = None,
        prompt_id: str | None = None,
        provider: str | None = None,
        model: str | None = None,
        temperature: float | None = None,
        max_tokens: int | None = None,
    ) -> AsyncIterator[str]:
        payload: dict[str, Any] = {"messages": messages}
        if system_prompt:
            payload["system_prompt"] = system_prompt
        if prompt_id:
            payload["prompt_id"] = prompt_id
        if provider:
            payload["provider"] = provider
        if model:
            payload["model"] = model
        if temperature is not None:
            payload["temperature"] = temperature
        if max_tokens is not None:
            payload["max_tokens"] = max_tokens

        try:
            async with self._client.stream("POST", "/v1/stream", json=payload) as resp:
                if resp.status_code != 200:
                    body = await resp.aread()
                    raise LLMUnavailableError(f"Stream request failed ({resp.status_code}): {body.decode()}")
                async for line in resp.aiter_lines():
                    if line.startswith("data: "):
                        import json
                        data = json.loads(line[6:])
                        if data.get("type") == "text_delta":
                            yield data.get("delta", "")
                        elif data.get("type") == "done":
                            return
                        elif data.get("type") == "error":
                            raise LLMUnavailableError(data.get("error", "Stream error"))
        except httpx.ConnectError as exc:
            raise LLMUnavailableError(f"pi-bridge not reachable: {exc}") from exc
        except httpx.TimeoutException as exc:
            raise LLMTimeoutError(f"pi-bridge stream timeout: {exc}") from exc

    async def agent_run(
        self,
        input_text: str,
        *,
        system_prompt: str | None = None,
        prompt_id: str | None = None,
        tools: list[dict[str, Any]] | None = None,
        provider: str | None = None,
        model: str | None = None,
        max_iterations: int | None = None,
        temperature: float | None = None,
        max_tokens: int | None = None,
    ) -> AgentResult:
        payload: dict[str, Any] = {"input": input_text}
        if system_prompt:
            payload["system_prompt"] = system_prompt
        if prompt_id:
            payload["prompt_id"] = prompt_id
        if tools:
            payload["tools"] = tools
        if provider:
            payload["provider"] = provider
        if model:
            payload["model"] = model
        if max_iterations is not None:
            payload["max_iterations"] = max_iterations
        if temperature is not None:
            payload["temperature"] = temperature
        if max_tokens is not None:
            payload["max_tokens"] = max_tokens

        data = await self._post("/v1/agent/run", payload)
        usage = data.get("total_usage", {})
        steps = [
            AgentStep(
                iteration=s.get("iteration", 0),
                tool_calls=s.get("tool_calls", []),
                usage=s.get("usage"),
            )
            for s in data.get("steps", [])
        ]
        return AgentResult(
            status=data.get("status", "completed"),
            output=data.get("output", ""),
            steps=steps,
            total_usage=LLMUsage(
                prompt_tokens=usage.get("prompt_tokens", 0),
                completion_tokens=usage.get("completion_tokens", 0),
                total_tokens=usage.get("total_tokens", 0),
            ),
        )

    async def generate_image(
        self,
        prompt: str,
        *,
        width: int = 1024,
        height: int = 1024,
    ) -> ImageResult:
        data = await self._post("/v1/image/generate", {
            "prompt": prompt,
            "width": width,
            "height": height,
        })
        return ImageResult(
            image_base64=data.get("image_base64", ""),
            mime_type=data.get("mime_type", "image/png"),
        )

    async def _post(self, path: str, payload: dict[str, Any]) -> dict[str, Any]:
        try:
            resp = await self._client.post(path, json=payload)
        except httpx.ConnectError as exc:
            raise LLMUnavailableError(f"pi-bridge not reachable: {exc}") from exc
        except httpx.TimeoutException as exc:
            logger.error("pi-bridge timeout on %s (provider=%s)", path, payload.get("provider"))
            raise LLMTimeoutError(f"pi-bridge timeout: {exc}") from exc

        if resp.status_code >= 400:
            error_data = resp.json() if resp.headers.get("content-type", "").startswith("application/json") else {}
            error_msg = error_data.get("error", resp.text)
            if resp.status_code == 422:
                raise LLMUnavailableError(f"pi-bridge config error: {error_msg}")
            raise LLMUnavailableError(f"pi-bridge error ({resp.status_code}): {error_msg}")

        return resp.json()
