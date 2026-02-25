"""
Binding Store — SQLite 持久化用户-Vault 绑定关系
"""
import sqlite3
import threading
from datetime import datetime, timezone
from pathlib import Path
from typing import Dict, Any

from app.shared.config import get_config
from app.shared.logger import setup_logger

logger = setup_logger("services.binding_store")

_db_conn: sqlite3.Connection | None = None
_db_lock = threading.Lock()


def _get_db_path() -> Path:
    config = get_config()
    return Path(config.binding_db_path)


def init_binding_db() -> sqlite3.Connection:
    """初始化 SQLite 数据库，建表并返回连接"""
    global _db_conn
    db_path = _get_db_path()
    db_path.parent.mkdir(parents=True, exist_ok=True)

    conn = sqlite3.connect(str(db_path), check_same_thread=False)
    conn.row_factory = sqlite3.Row
    conn.execute("""
        CREATE TABLE IF NOT EXISTS user_vault_binding (
            user_id    TEXT PRIMARY KEY,
            vault_id   TEXT NOT NULL,
            bound_at   TEXT NOT NULL,
            source     TEXT NOT NULL,
            vault_name TEXT
        )
    """)
    conn.commit()
    _db_conn = conn
    logger.info("Binding SQLite initialized: %s", db_path)
    return conn


def get_db() -> sqlite3.Connection:
    """获取数据库连接（懒初始化）"""
    global _db_conn
    if _db_conn is None:
        return init_binding_db()
    return _db_conn


def create_binding(
    user_id: str,
    vault_id: str,
    source: str,
    vault_name: str | None = None,
) -> Dict[str, Any] | None:
    """创建绑定记录。若已存在（并发竞态）返回 None 而非抛异常。"""
    with _db_lock:
        conn = get_db()
        bound_at = datetime.now(timezone.utc).isoformat()
        cursor = conn.execute(
            """
            INSERT OR IGNORE INTO user_vault_binding (user_id, vault_id, bound_at, source, vault_name)
            VALUES (?, ?, ?, ?, ?)
            """,
            (user_id, vault_id, bound_at, source, vault_name),
        )
        conn.commit()
    if cursor.rowcount == 0:
        logger.warning("Binding already exists (concurrent race): user_id=%s", user_id[:16])
        return None
    logger.info("Binding created in SQLite: user_id=%s, vault_id=%s, source=%s", user_id[:16], vault_id[:16], source)
    return {
        "user_id": user_id,
        "vault_id": vault_id,
        "bound_at": bound_at,
        "source": source,
        "vault_name": vault_name,
    }


def get_binding(user_id: str) -> Dict[str, Any] | None:
    """查询单个用户的绑定记录"""
    with _db_lock:
        conn = get_db()
        row = conn.execute(
            "SELECT user_id, vault_id, bound_at, source, vault_name FROM user_vault_binding WHERE user_id = ?",
            (user_id,),
        ).fetchone()
    if row is None:
        return None
    return dict(row)


def list_bindings() -> list[Dict[str, Any]]:
    """列出所有绑定记录"""
    with _db_lock:
        conn = get_db()
        rows = conn.execute(
            "SELECT user_id, vault_id, bound_at, source, vault_name FROM user_vault_binding"
        ).fetchall()
    return [dict(r) for r in rows]
