"""
Auth Domain Services
"""
import time
import hashlib
import hmac
import base64

from app.shared.config import get_config


def generate_token(user_id: str) -> str:
    """生成 HMAC-SHA256 签名的 Token"""
    config = get_config()
    timestamp = str(int(time.time()))
    payload = f"{user_id}:{timestamp}"
    signature = hmac.new(
        config.token_secret.encode(),
        payload.encode(),
        hashlib.sha256
    ).hexdigest()
    token_data = f"{payload}:{signature}"
    return base64.b64encode(token_data.encode()).decode()
