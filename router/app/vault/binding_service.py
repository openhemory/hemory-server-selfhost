"""
Vault Binding Service — 双写逻辑（SQLite + Redis）和启动恢复
"""
from typing import Dict, Any

from app.shared.binding_store import create_binding, get_binding, list_bindings
from app.shared.redis import RedisService
from app.shared.logger import setup_logger

logger = setup_logger("services.binding")


class BindingService:
    _instance = None

    def __new__(cls):
        if cls._instance is None:
            cls._instance = super().__new__(cls)
        return cls._instance

    def __init__(self):
        self._redis = RedisService()

    def bind_user_to_vault(
        self,
        user_id: str,
        vault_id: str,
        source: str,
        vault_name: str | None = None,
    ) -> Dict[str, Any] | None:
        """创建绑定关系（先 SQLite 再 Redis）。并发竞态时返回 None。"""
        # 1. 先写 SQLite（持久化，INSERT OR IGNORE）
        record = create_binding(user_id, vault_id, source, vault_name)
        if record is None:
            # 并发竞态：另一个请求已完成插入
            return None

        # 2. 再写 Redis（运行时查询）
        try:
            self._redis.store_user_vault_binding(
                user_id=user_id,
                vault_id=vault_id,
                bound_at=record["bound_at"],
                source=source,
                vault_name=vault_name,
            )
        except Exception as e:
            logger.error(
                "Failed to write binding to Redis (SQLite OK, will recover on restart): "
                "user_id=%s, vault_id=%s, error=%s",
                user_id[:16], vault_id[:16], e,
            )

        logger.info(
            "Vault binding created: user_id=%s, vault_id=%s, source=%s",
            user_id[:16], vault_id[:16], source,
        )
        return record

    def get_user_binding(self, user_id: str) -> Dict[str, Any] | None:
        """查询用户绑定（优先 Redis）"""
        binding = self._redis.get_user_vault_binding(user_id)
        if binding:
            return binding
        # Redis miss → 查 SQLite
        return get_binding(user_id)

    def is_user_bound(self, user_id: str) -> bool:
        return self.get_user_binding(user_id) is not None

    def restore_bindings_to_redis(self) -> int:
        """启动恢复：从 SQLite 加载所有绑定到 Redis（不覆盖已存在的）"""
        all_bindings = list_bindings()
        restored = 0
        for b in all_bindings:
            user_id = b["user_id"]
            # 如果 Redis 中已存在，跳过
            if self._redis.get_user_vault_binding(user_id) is not None:
                continue
            try:
                self._redis.store_user_vault_binding(
                    user_id=user_id,
                    vault_id=b["vault_id"],
                    bound_at=b["bound_at"],
                    source=b["source"],
                    vault_name=b.get("vault_name"),
                )
                restored += 1
            except Exception as e:
                logger.error("Failed to restore binding to Redis: user_id=%s, error=%s", user_id[:16], e)

        logger.info("Restored %d vault bindings from SQLite", restored)
        return restored
