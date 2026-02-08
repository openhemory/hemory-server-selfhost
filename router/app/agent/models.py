"""
Agent Domain Models
"""
from pydantic import BaseModel


class ChatMessage(BaseModel):
    role: str
    content: str


class ChatRequest(BaseModel):
    conversation_id: str
    messages: list[ChatMessage]
    stream: bool = True
    language: str = "zh-CN"


class GenerateImageRequest(BaseModel):
    conversation_id: str
    prompt: str
    style: str | None = None
