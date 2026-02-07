"""
Redis Service - 状态管理
"""
import redis
import json
import time
from typing import Optional, Dict, Any

from app.shared.config import get_config
from app.shared.logger import setup_logger

logger = setup_logger("services.redis")


class RedisService:
    _instance = None
    _client = None
    
    def __new__(cls):
        if cls._instance is None:
            cls._instance = super().__new__(cls)
        return cls._instance
    
    def __init__(self):
        if RedisService._client is None:
            config = get_config()
            redis_kwargs = {
                "host": config.redis.host,
                "port": config.redis.port,
                "db": config.redis.db,
                "decode_responses": True
            }
            if config.redis.password:
                redis_kwargs["password"] = config.redis.password
            if config.redis.tls:
                redis_kwargs["ssl"] = True
                redis_kwargs["ssl_cert_reqs"] = None
            
            RedisService._client = redis.Redis(**redis_kwargs)
            logger.info(f"Redis connected: {config.redis.host}:{config.redis.port}")
    
    @property
    def client(self):
        return RedisService._client

    # Token 管理
    def store_token(self, token: str, user_id: str):
        self.client.set(f"auth_token:{token}", user_id, ex=86400)

    def store_user_token(self, user_id: str, token: str):
        self.client.set(f"user_token:{user_id}", token, ex=86400)

    def get_user_id_by_token(self, token: str, extend_ttl: bool = True) -> Optional[str]:
        user_id = self.client.get(f"auth_token:{token}")
        if user_id and extend_ttl:
            self.client.expire(f"auth_token:{token}", 86400)
            self.client.expire(f"user_token:{user_id}", 86400)
        return user_id

    def get_user_token(self, user_id: str) -> Optional[str]:
        return self.client.get(f"user_token:{user_id}")

    def store_user_language(self, user_id: str, language: str):
        self.client.set(f"user_language:{user_id}", language)

    def get_user_language(self, user_id: str) -> str:
        return self.client.get(f"user_language:{user_id}") or "en"

    # 会话管理
    def store_session(self, session_id: str, session_data: Dict[str, Any]):
        mapping = {}
        for k, v in session_data.items():
            if isinstance(v, bool):
                mapping[k] = int(v)
            elif isinstance(v, (str, int, float)):
                mapping[k] = v
            else:
                mapping[k] = json.dumps(v)
        self.client.hset(f"session:{session_id}", mapping=mapping)
        self.client.expire(f"session:{session_id}", 82800)

    def get_session(self, session_id: str, extend_ttl: bool = True) -> Optional[Dict[str, Any]]:
        data = self.client.hgetall(f"session:{session_id}")
        if not data:
            return None
        if extend_ttl:
            self.client.expire(f"session:{session_id}", 82800)
        
        parsed = {}
        for k, v in data.items():
            if k in ["segments", "metadata"]:
                try:
                    parsed[k] = json.loads(v)
                except:
                    parsed[k] = v
            elif k == "requiresPreview":
                parsed[k] = bool(int(v))
            elif k in ["duration", "startTime", "createdAt"]:
                try:
                    parsed[k] = int(v)
                except:
                    parsed[k] = v
            else:
                parsed[k] = v
        return parsed

    def update_segment_status(self, session_id: str, segment_type: str,
                              upload_status: Optional[str] = None,
                              transcribe_status: Optional[str] = None,
                              transcribe_job_id: Optional[str] = None,
                              conversation_hash: Optional[str] = None):
        session = self.get_session(session_id)
        if not session:
            return
        segments = session.get("segments", {})
        segment = segments.get(segment_type, {})
        if upload_status:
            segment["uploadStatus"] = upload_status
        if transcribe_status:
            segment["transcribeStatus"] = transcribe_status
        if transcribe_job_id:
            segment["transcribeJobId"] = transcribe_job_id
        if conversation_hash:
            segment["conversationHash"] = conversation_hash
        segments[segment_type] = segment
        self.client.hset(f"session:{session_id}", "segments", json.dumps(segments))

    def delete_session(self, session_id: str):
        self.client.delete(f"session:{session_id}")

    def log_login(self, user_id: str, device_info: Dict[str, Any]):
        log_entry = json.dumps({"timestamp": int(time.time()), "userId": user_id, "deviceInfo": device_info})
        self.client.lpush("login_logs", log_entry)
        self.client.ltrim("login_logs", 0, 999)

    # 转写任务管理
    def store_transcribe_job(self, user_id: str, conversation_hash: str, segment_type: str, 
                             transcribe_job_id: str, provider: str):
        key = f"transcribe:{user_id}:{conversation_hash}:{segment_type}"
        self.client.hset(key, mapping={
            "transcribeJobId": transcribe_job_id,
            "provider": provider,
            "status": "in_progress",
            "createdAt": int(time.time())
        })
        self.client.expire(key, 7 * 86400)

    def get_transcribe_job(self, user_id: str, conversation_hash: str, segment_type: str) -> Optional[Dict]:
        key = f"transcribe:{user_id}:{conversation_hash}:{segment_type}"
        data = self.client.hgetall(key)
        return dict(data) if data else None

    def update_transcribe_job_status(self, user_id: str, conversation_hash: str, segment_type: str, status: str):
        key = f"transcribe:{user_id}:{conversation_hash}:{segment_type}"
        self.client.hset(key, "status", status)

    # Agent 执行结果缓存管理
    def save_agent_result_state(self, conversation_id: str, agent_id: str, result_url: str, 
                                 usage: Dict[str, Any], status: str = "generated"):
        """保存 Agent 执行结果状态（7天缓存）"""
        key = f"agent_result:{conversation_id}:{agent_id}"
        self.client.hset(key, mapping={
            "status": status,
            "result_url": result_url,
            "created_at": int(time.time()),
            "usage": json.dumps(usage)
        })
        self.client.expire(key, 7 * 86400)

    def get_agent_result_state(self, conversation_id: str, agent_id: str) -> Optional[Dict[str, Any]]:
        """获取 Agent 执行结果状态"""
        key = f"agent_result:{conversation_id}:{agent_id}"
        data = self.client.hgetall(key)
        if not data:
            return None
        parsed = dict(data)
        if "usage" in parsed:
            try:
                parsed["usage"] = json.loads(parsed["usage"])
            except:
                pass
        return parsed

    def update_agent_result_status(self, conversation_id: str, agent_id: str, status: str):
        """更新 Agent 结果状态"""
        key = f"agent_result:{conversation_id}:{agent_id}"
        self.client.hset(key, "status", status)

    def delete_agent_result_state(self, conversation_id: str, agent_id: str):
        """删除 Agent 执行结果状态（用于 force 重新执行）"""
        key = f"agent_result:{conversation_id}:{agent_id}"
        self.client.delete(key)
