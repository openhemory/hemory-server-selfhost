"""
Validators Utility
"""
import uuid
import hashlib
import time


def generate_session_id() -> str:
    """生成会话 ID"""
    return f"sess_{uuid.uuid4().hex[:12]}"


def generate_conversation_hash(user_id: str, timestamp: int) -> str:
    """生成对话哈希"""
    data = f"{user_id}:{timestamp}"
    return hashlib.sha256(data.encode()).hexdigest()[:16]


def validate_embedding(embedding: list, expected_dim: int = 256) -> bool:
    """验证 embedding 维度和值"""
    if len(embedding) != expected_dim:
        return False
    for val in embedding:
        if not isinstance(val, (int, float)) or val != val:  # NaN check
            return False
    return True
