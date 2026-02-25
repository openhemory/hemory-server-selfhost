"""
Redis Service - 状态管理
"""
import redis
import json
import time
from typing import Dict, Any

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

    # 用户语言偏好（保留）
    def store_user_language(self, user_id: str, language: str):
        self.client.set(f"user_language:{user_id}", language)

    def get_user_language(self, user_id: str) -> str:
        return self.client.get(f"user_language:{user_id}") or "en"

    # 会话管理（Transcription Session）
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

    def get_session(self, session_id: str, extend_ttl: bool = True) -> Dict[str, Any] | None:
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
                              upload_status: str | None = None,
                              transcribe_status: str | None = None,
                              transcribe_job_id: str | None = None,
                              conversation_hash: str | None = None):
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

    def get_transcribe_job(self, user_id: str, conversation_hash: str, segment_type: str) -> Dict | None:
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

    def get_agent_result_state(self, conversation_id: str, agent_id: str) -> Dict[str, Any] | None:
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

    # ── Auth Session 管理 ──────────────────────────────────────

    def create_auth_session(self, session_id: str, user_id: str, 
                            device_info: Dict[str, Any] | None = None,
                            refresh_token_hash: str | None = None,
                            vault_endpoint: str = "") -> Dict[str, Any]:
        """创建 auth session（30 天 TTL）"""
        now = int(time.time())
        session_data = {
            "user_id": user_id,
            "device_info": json.dumps(device_info) if device_info else "{}",
            "refresh_token_hash": refresh_token_hash or "",
            "vault_endpoint": vault_endpoint,
            "created_at": now,
            "last_active_at": now
        }
        key = f"auth_session:{session_id}"
        self.client.hset(key, mapping=session_data)
        
        from app.shared.config import get_config
        ttl = get_config().refresh_token_ttl
        self.client.expire(key, ttl)
        
        # 记录用户的 session（用于撤销所有 session）
        self.client.sadd(f"user_sessions:{user_id}", session_id)
        self.client.expire(f"user_sessions:{user_id}", ttl)
        
        return {"session_id": session_id, **session_data}

    def get_auth_session(self, session_id: str) -> Dict[str, Any] | None:
        """获取 auth session"""
        key = f"auth_session:{session_id}"
        data = self.client.hgetall(key)
        if not data:
            return None
        parsed = dict(data)
        if "device_info" in parsed:
            try:
                parsed["device_info"] = json.loads(parsed["device_info"])
            except:
                pass
        for int_field in ["created_at", "last_active_at"]:
            if int_field in parsed:
                try:
                    parsed[int_field] = int(parsed[int_field])
                except:
                    pass
        return parsed

    def update_session_activity(self, session_id: str):
        """更新 session 活跃时间并重置 TTL"""
        key = f"auth_session:{session_id}"
        if self.client.exists(key):
            self.client.hset(key, "last_active_at", int(time.time()))
            from app.shared.config import get_config
            self.client.expire(key, get_config().refresh_token_ttl)

    def delete_auth_session(self, session_id: str):
        """删除 auth session"""
        key = f"auth_session:{session_id}"
        session = self.get_auth_session(session_id)
        if session:
            user_id = session.get("user_id")
            if user_id:
                self.client.srem(f"user_sessions:{user_id}", session_id)
        self.client.delete(key)

    def delete_all_user_sessions(self, user_id: str):
        """删除用户的所有 auth session"""
        sessions_key = f"user_sessions:{user_id}"
        session_ids = self.client.smembers(sessions_key)
        for sid in session_ids:
            self.client.delete(f"auth_session:{sid}")
        self.client.delete(sessions_key)

    # ── Refresh Token 管理 ──────────────────────────────────────

    def store_refresh_token(self, token_hash: str, user_id: str, 
                            session_id: str) -> None:
        """存储 refresh token（以 hash 为 key，TTL 从配置读取）"""
        from app.shared.config import get_config
        config = get_config()
        ttl = config.refresh_token_ttl
        
        now = int(time.time())
        key = f"refresh_token:{token_hash}"
        self.client.hset(key, mapping={
            "user_id": user_id,
            "session_id": session_id,
            "created_at": now,
            "expires_at": now + ttl,
            "used": "false"
        })
        self.client.expire(key, ttl)
        
        # 记录用户的 refresh token（用于撤销所有 token）
        self.client.sadd(f"user_refresh_tokens:{user_id}", token_hash)
        self.client.expire(f"user_refresh_tokens:{user_id}", ttl)

    def get_refresh_token(self, token_hash: str) -> Dict[str, Any] | None:
        """获取 refresh token 记录"""
        key = f"refresh_token:{token_hash}"
        data = self.client.hgetall(key)
        if not data:
            return None
        parsed = dict(data)
        for int_field in ["created_at", "expires_at"]:
            if int_field in parsed:
                try:
                    parsed[int_field] = int(parsed[int_field])
                except:
                    pass
        return parsed

    def delete_refresh_token(self, token_hash: str):
        """删除 refresh token"""
        key = f"refresh_token:{token_hash}"
        token_data = self.get_refresh_token(token_hash)
        if token_data:
            user_id = token_data.get("user_id")
            if user_id:
                self.client.srem(f"user_refresh_tokens:{user_id}", token_hash)
        self.client.delete(key)

    def mark_token_used(self, token_hash: str):
        """
        标记 refresh token 为已使用（保留 1 小时用于重用检测）
        
        注意：此方法已废弃，使用 atomic_check_and_mark_token_used 代替
        """
        key = f"refresh_token:{token_hash}"
        token_data = self.get_refresh_token(token_hash)
        if token_data:
            self.client.hset(key, "used", "true")
            self.client.expire(key, 3600)

    def detect_token_reuse(self, token_hash: str) -> bool:
        """
        检测 refresh token 是否被重用（已标记为 used 的 token 再次被提交）
        
        注意：此方法已废弃，使用 atomic_check_and_mark_token_used 代替
        """
        key = f"refresh_token:{token_hash}"
        data = self.client.hgetall(key)
        if data and data.get("used") == "true":
            return True
        return False

    def atomic_check_and_mark_token_used(self, token_hash: str) -> bool:
        """
        原子性检查并标记 refresh token 为已使用（防止并发双花）
        
        使用 Redis Lua 脚本确保原子性：
        - 如果 token 不存在 → 返回 False（token 无效）
        - 如果 token 已标记 used:true → 返回 True（检测到重用）
        - 如果 token 未使用 → 标记 used:true，设置 1h TTL，返回 False（正常使用）
        
        Returns:
            True: 检测到 token 重用（安全威胁）
            False: token 正常使用或不存在
        """
        lua_script = """
        local key = KEYS[1]
        local exists = redis.call('EXISTS', key)
        if exists == 0 then
            return -1
        end
        local used = redis.call('HGET', key, 'used')
        if used == 'true' then
            return 1
        end
        redis.call('HSET', key, 'used', 'true')
        redis.call('EXPIRE', key, 3600)
        return 0
        """
        key = f"refresh_token:{token_hash}"
        result = self.client.eval(lua_script, 1, key)
        
        if result == -1:
            return False  # token 不存在
        elif result == 1:
            return True   # 检测到重用
        else:
            return False  # 正常使用

    def revoke_all_user_tokens(self, user_id: str):
        """撤销用户的所有 refresh token 和 auth session（安全事件）"""
        # 删除所有 refresh token
        tokens_key = f"user_refresh_tokens:{user_id}"
        token_hashes = self.client.smembers(tokens_key)
        for th in token_hashes:
            self.client.delete(f"refresh_token:{th}")
        self.client.delete(tokens_key)
        
        # 删除所有 auth session
        self.delete_all_user_sessions(user_id)

    # ── Vault Registry 管理 ──────────────────────────────────────

    VAULT_REGISTRY_TTL = 300  # 5 minutes

    def store_vault_registry(self, vault_id: str, endpoints: list[Dict[str, Any]]) -> None:
        """存储或更新 Vault 注册信息（全量覆盖，刷新 TTL）"""
        from datetime import datetime, timezone
        key = f"vault_registry:{vault_id}"
        now = datetime.now(timezone.utc).isoformat()
        self.client.hset(key, mapping={
            "vault_id": vault_id,
            "endpoints": json.dumps(endpoints),
            "registered_at": now,
            "last_heartbeat_at": now,
        })
        self.client.expire(key, self.VAULT_REGISTRY_TTL)
        logger.debug(f"Vault registry stored: {vault_id}, endpoints={len(endpoints)}")

    def get_vault_registry(self, vault_id: str) -> Dict[str, Any] | None:
        """获取单个 Vault 注册信息"""
        key = f"vault_registry:{vault_id}"
        data = self.client.hgetall(key)
        if not data:
            return None
        parsed = dict(data)
        if "endpoints" in parsed:
            try:
                parsed["endpoints"] = json.loads(parsed["endpoints"])
            except Exception:
                parsed["endpoints"] = []
        return parsed

    def list_vault_registries(self) -> list[Dict[str, Any]]:
        """列出所有已注册的 Vault"""
        results = []
        cursor = 0
        while True:
            cursor, keys = self.client.scan(cursor, match="vault_registry:*", count=100)
            for key in keys:
                data = self.client.hgetall(key)
                if data:
                    parsed = dict(data)
                    if "endpoints" in parsed:
                        try:
                            parsed["endpoints"] = json.loads(parsed["endpoints"])
                        except Exception:
                            parsed["endpoints"] = []
                    results.append(parsed)
            if cursor == 0:
                break
        return results

    # ── User-Vault Binding 管理 ──────────────────────────────────────

    def store_user_vault_binding(self, user_id: str, vault_id: str, bound_at: str,
                                  source: str, vault_name: str | None = None) -> None:
        """存储用户-Vault 绑定关系（无 TTL，永久保存）"""
        key = f"user_vault_binding:{user_id}"
        mapping = {
            "vault_id": vault_id,
            "bound_at": bound_at,
            "source": source,
            "vault_name": vault_name or "",
        }
        self.client.hset(key, mapping=mapping)
        logger.info("User-vault binding stored in Redis: user_id=%s, vault_id=%s", user_id[:16], vault_id[:16])

    def get_user_vault_binding(self, user_id: str) -> Dict[str, Any] | None:
        """查询用户-Vault 绑定关系"""
        key = f"user_vault_binding:{user_id}"
        data = self.client.hgetall(key)
        if not data:
            return None
        parsed = dict(data)
        if parsed.get("vault_name") == "":
            parsed["vault_name"] = None
        return parsed

    def delete_user_vault_binding(self, user_id: str) -> None:
        """删除用户-Vault 绑定关系"""
        key = f"user_vault_binding:{user_id}"
        self.client.delete(key)
        logger.info("User-vault binding deleted from Redis: user_id=%s", user_id[:16])

    def cache_vault_health(self, vault_id: str, endpoint_url: str, healthy: bool) -> None:
        """缓存 Vault endpoint 健康探测结果（30 秒 TTL）"""
        import hashlib
        url_hash = hashlib.md5(endpoint_url.encode()).hexdigest()[:12]
        key = f"vault_health:{vault_id}:{url_hash}"
        self.client.set(key, "true" if healthy else "false", ex=30)

    def get_vault_health(self, vault_id: str, endpoint_url: str) -> bool | None:
        """获取缓存的健康探测结果，None 表示未缓存"""
        import hashlib
        url_hash = hashlib.md5(endpoint_url.encode()).hexdigest()[:12]
        key = f"vault_health:{vault_id}:{url_hash}"
        val = self.client.get(key)
        if val is None:
            return None
        return val == "true"
