"""单 admin 用户 JSON 存储 — bcrypt 密码哈希。"""

import hashlib
import json
import logging
from pathlib import Path

import bcrypt

logger = logging.getLogger(__name__)

_ADMIN_FILE = ".admin.json"
_USER_ID = hashlib.sha256("admin".encode()).hexdigest()[:16]


class AdminStore:
    """管理 admin 用户的创建与验证，数据存储在 {data_path}/.admin.json。"""

    def __init__(self, data_path: Path) -> None:
        self._data_path = data_path
        self._file = data_path / _ADMIN_FILE

    def is_initialized(self) -> bool:
        """admin 是否已设置。"""
        return self._file.exists()

    def setup_admin(self, password: str) -> dict:
        """创建 admin 用户，返回 user info dict。"""
        if self.is_initialized():
            raise RuntimeError("Admin 已初始化，不可重复设置")

        pw_hash = bcrypt.hashpw(password.encode(), bcrypt.gensalt()).decode()
        record = {
            "user_id": _USER_ID,
            "username": "admin",
            "password_hash": pw_hash,
        }
        self._data_path.mkdir(parents=True, exist_ok=True)
        self._file.write_text(json.dumps(record, ensure_ascii=False))
        self._file.chmod(0o600)

        logger.info("Admin 用户已创建 (user_id=%s)", _USER_ID)
        return {"user_id": _USER_ID, "username": "admin"}

    def change_password(self, new_password: str) -> None:
        """更新 admin 密码（需已初始化）。"""
        record = self._load()
        if record is None:
            raise RuntimeError("Admin 未初始化，无法更改密码")
        pw_hash = bcrypt.hashpw(new_password.encode(), bcrypt.gensalt()).decode()
        record["password_hash"] = pw_hash
        self._file.write_text(json.dumps(record, ensure_ascii=False))
        self._file.chmod(0o600)
        logger.info("Admin 密码已更新")

    def verify_password(self, password: str) -> dict | None:
        """验证密码，成功返回 user info，失败返回 None。"""
        record = self._load()
        if record is None:
            return None
        if bcrypt.checkpw(password.encode(), record["password_hash"].encode()):
            return {"user_id": record["user_id"], "username": record["username"]}
        return None

    def get_admin_info(self) -> dict | None:
        """返回 admin 信息（不含密码）。"""
        record = self._load()
        if record is None:
            return None
        return {"user_id": record["user_id"], "username": record["username"]}

    def get_password_hash(self) -> str | None:
        """返回密码 hash（供 admin 页面 Basic Auth 用）。"""
        record = self._load()
        if record is None:
            return None
        return record["password_hash"]

    def _load(self) -> dict | None:
        if not self._file.exists():
            return None
        try:
            return json.loads(self._file.read_text())
        except (json.JSONDecodeError, OSError):
            logger.warning("admin 数据文件损坏")
            return None
