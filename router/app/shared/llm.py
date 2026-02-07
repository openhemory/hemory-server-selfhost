"""
LLM Service - OpenRouter API Integration
"""
from openai import OpenAI
from typing import AsyncIterator, Dict, Any, List, Optional

from app.shared.config import get_config
from app.shared.logger import setup_logger

logger = setup_logger("services.llm")


class LLMService:
    """OpenRouter LLM Service"""

    def __init__(self, api_key: str = None, base_url: str = None):
        config = get_config()
        self.api_key = api_key or config.openrouter.api_key
        self.base_url = base_url or config.openrouter.base_url
        
        self.client = OpenAI(
            api_key=self.api_key,
            base_url=self.base_url,
            timeout=300.0,
            max_retries=2
        )
        self.site_url = "https://hemory.net"
        self.site_name = "Hemory"
        logger.info(f"LLMService initialized: {self.base_url}")

    async def generate_stream(
        self,
        model: str,
        messages: List[Dict[str, str]],
        temperature: float = 0.7,
        max_tokens: int = 1000,
        top_p: float = 0.9,
        **kwargs
    ) -> AsyncIterator[str]:
        """Stream text generation (yields tokens)"""
        try:
            logger.info(f"LLM stream: model={model}, messages={len(messages)}, max_tokens={max_tokens}")

            response = self.client.chat.completions.create(
                model=model,
                messages=messages,
                temperature=temperature,
                max_tokens=max_tokens,
                top_p=top_p,
                stream=True,
                extra_headers={
                    "HTTP-Referer": self.site_url,
                    "X-Title": self.site_name
                },
                **kwargs
            )

            token_count = 0
            full_content = ""
            finish_reason = None

            for chunk in response:
                if chunk.choices:
                    if chunk.choices[0].delta.content:
                        content = chunk.choices[0].delta.content
                        full_content += content
                        token_count += 1
                        yield content
                    if chunk.choices[0].finish_reason:
                        finish_reason = chunk.choices[0].finish_reason

            logger.info(f"LLM stream: tokens~{token_count}, len={len(full_content)}, finish={finish_reason}")

        except Exception as e:
            logger.error(f"OpenRouter API error (stream): {type(e).__name__}: {str(e)}")
            raise Exception(f"OpenRouter API error: {str(e)}")

    def generate(
        self,
        model: str,
        messages: List[Dict[str, str]],
        temperature: float = 0.7,
        max_tokens: int = 1000,
        top_p: float = 0.9,
        **kwargs
    ) -> Dict[str, Any]:
        """Non-streaming text generation"""
        try:
            logger.info(f"LLM generate: model={model}, messages={len(messages)}, max_tokens={max_tokens}")

            response = self.client.chat.completions.create(
                model=model,
                messages=messages,
                temperature=temperature,
                max_tokens=max_tokens,
                top_p=top_p,
                stream=False,
                extra_headers={
                    "HTTP-Referer": self.site_url,
                    "X-Title": self.site_name
                },
                **kwargs
            )

            if not response or not response.choices or not response.choices[0].message:
                raise Exception("OpenRouter API returned empty response")

            finish_reason = response.choices[0].finish_reason

            result = {
                "content": response.choices[0].message.content,
                "usage": {
                    "prompt_tokens": response.usage.prompt_tokens if response.usage else 0,
                    "completion_tokens": response.usage.completion_tokens if response.usage else 0,
                    "total_tokens": response.usage.total_tokens if response.usage else 0
                },
                "finish_reason": finish_reason
            }

            logger.info(f"LLM response: tokens={result['usage']['total_tokens']}, len={len(result['content'])}")
            return result

        except Exception as e:
            logger.error(f"OpenRouter API error: {type(e).__name__}: {str(e)}")
            raise Exception(f"OpenRouter API error: {str(e)}")

    def generate_image(
        self,
        model: str,
        prompt: str,
        size: str = "1024x1792",
        quality: str = "standard",
        **kwargs
    ) -> Dict[str, Any]:
        """Generate image using OpenRouter"""
        try:
            logger.info(f"LLM image gen: model={model}, prompt_len={len(prompt)}")

            messages = [{"role": "user", "content": prompt}]
            extra_body = {"modalities": ["image", "text"]}

            api_params = {
                "model": model,
                "messages": messages,
                "temperature": kwargs.get("temperature", 1.0),
                "top_p": kwargs.get("top_p", 0.95),
                "stream": False,
                "extra_headers": {
                    "HTTP-Referer": self.site_url,
                    "X-Title": self.site_name
                },
                "extra_body": extra_body
            }

            max_tokens = kwargs.get("max_tokens")
            if max_tokens is not None:
                api_params["max_tokens"] = max_tokens

            response = self.client.chat.completions.create(**api_params)

            image_data = None
            text_content = ""
            image_url = None

            if response.choices and len(response.choices) > 0:
                message = response.choices[0].message

                if hasattr(message, 'content') and message.content:
                    text_content = message.content

                if hasattr(message, 'images') and message.images:
                    first_image = message.images[0]
                    if hasattr(first_image, 'url'):
                        image_url = first_image.url
                    elif isinstance(first_image, dict):
                        image_url = first_image.get('url')

                    if image_url and image_url.startswith('data:image/') and ';base64,' in image_url:
                        image_data = image_url.split(';base64,')[1]

            usage = {
                "prompt_tokens": response.usage.prompt_tokens if response.usage else len(prompt) // 4,
                "completion_tokens": response.usage.completion_tokens if response.usage else 0,
                "total_tokens": response.usage.total_tokens if response.usage else len(prompt) // 4
            }

            if image_data:
                return {"image_data": image_data, "mime_type": "image/png", "text": text_content, "usage": usage}
            elif image_url:
                return {"image_url": image_url, "text": text_content, "usage": usage}
            else:
                raise Exception(f"Image generation failed: No image data returned")

        except Exception as e:
            logger.error(f"OpenRouter image gen error: {type(e).__name__}: {str(e)}")
            raise Exception(f"OpenRouter image generation error: {str(e)}")


_llm_service: Optional[LLMService] = None


def get_llm_service() -> LLMService:
    """Get LLM Service singleton"""
    global _llm_service
    if _llm_service is None:
        _llm_service = LLMService()
    return _llm_service
