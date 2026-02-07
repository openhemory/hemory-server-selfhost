"""
Agent Domain Models
"""
from pydantic import BaseModel
from typing import Optional, List


class ChatMessage(BaseModel):
    role: str
    content: str


class ChatRequest(BaseModel):
    conversation_id: str
    messages: List[ChatMessage]
    stream: bool = True
    language: str = "zh-CN"


class GenerateImageRequest(BaseModel):
    conversation_id: str
    prompt: str
    style: Optional[str] = None
