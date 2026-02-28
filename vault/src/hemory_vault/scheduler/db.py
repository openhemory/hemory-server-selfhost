"""Task database operations (SQLite)."""

from __future__ import annotations

import json
import logging
import sqlite3
from datetime import datetime, timezone
from pathlib import Path

from hemory_vault.scheduler.models import Task, TaskStatus, Worker, WorkerStatus

logger = logging.getLogger(__name__)

# --- Schema ---

_SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS tasks (
    task_id TEXT PRIMARY KEY,
    type TEXT NOT NULL,
    user_id TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'queued',
    priority INTEGER NOT NULL DEFAULT 50,
    params TEXT NOT NULL DEFAULT '{}',
    result TEXT,
    error TEXT,
    progress REAL DEFAULT 0.0,
    step TEXT,
    worker_id TEXT,
    resource_requirement TEXT,
    created_at TEXT NOT NULL,
    assigned_at TEXT,
    completed_at TEXT,
    updated_at TEXT,
    retry_count INTEGER DEFAULT 0,
    max_retries INTEGER DEFAULT 3
);
CREATE INDEX IF NOT EXISTS idx_tasks_status ON tasks(status);
CREATE INDEX IF NOT EXISTS idx_tasks_user ON tasks(user_id);
CREATE INDEX IF NOT EXISTS idx_tasks_priority ON tasks(status, priority, created_at);

CREATE TABLE IF NOT EXISTS workers (
    worker_id TEXT PRIMARY KEY,
    resource_profile TEXT NOT NULL,
    capabilities TEXT NOT NULL,
    max_concurrent_tasks INTEGER NOT NULL,
    available_slots INTEGER NOT NULL,
    hardware TEXT,
    status TEXT NOT NULL DEFAULT 'idle',
    last_heartbeat TEXT NOT NULL,
    registered_at TEXT NOT NULL,
    memory_usage REAL DEFAULT 0.0,
    gpu_usage REAL DEFAULT 0.0,
    active_tasks TEXT DEFAULT '[]'
);
CREATE INDEX IF NOT EXISTS idx_workers_status ON workers(status);
"""


def init_task_db(db_path: Path) -> sqlite3.Connection:
    db_path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(db_path), check_same_thread=False)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA journal_mode=WAL")
    conn.execute("PRAGMA busy_timeout=5000")
    conn.executescript(_SCHEMA_SQL)
    conn.commit()
    logger.info("Task DB initialized: %s", db_path)
    return conn


def _now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


# --- Tasks CRUD ---

def insert_task(conn: sqlite3.Connection, task: Task) -> None:
    now = _now_iso()
    conn.execute(
        """INSERT INTO tasks
           (task_id, type, user_id, status, priority, params,
            resource_requirement, created_at, updated_at, max_retries)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
        (
            task.task_id, task.type, task.user_id, task.status.value,
            task.priority, json.dumps(task.params),
            json.dumps(task.resource_requirement) if task.resource_requirement else None,
            task.created_at.isoformat() if task.created_at else now,
            now, task.max_retries,
        ),
    )
    conn.commit()


def get_task(conn: sqlite3.Connection, task_id: str) -> Task | None:
    row = conn.execute("SELECT * FROM tasks WHERE task_id = ?", (task_id,)).fetchone()
    if row is None:
        return None
    return _row_to_task(row)


def update_task_status(
    conn: sqlite3.Connection,
    task_id: str,
    status: TaskStatus,
    *,
    worker_id: str | None = None,
    progress: float | None = None,
    step: str | None = None,
    result: dict | None = None,
    error: str | None = None,
    increment_retry: bool = False,
) -> bool:
    now = _now_iso()
    sets: list[str] = ["status = ?", "updated_at = ?"]
    vals: list = [status.value, now]

    if worker_id is not None:
        sets.append("worker_id = ?")
        vals.append(worker_id)
    if progress is not None:
        sets.append("progress = ?")
        vals.append(progress)
    if step is not None:
        sets.append("step = ?")
        vals.append(step)
    if result is not None:
        sets.append("result = ?")
        vals.append(json.dumps(result))
    if error is not None:
        sets.append("error = ?")
        vals.append(error)
    if status == TaskStatus.ASSIGNED:
        sets.append("assigned_at = ?")
        vals.append(now)
    if status in (TaskStatus.COMPLETED, TaskStatus.FAILED):
        sets.append("completed_at = ?")
        vals.append(now)
    if increment_retry:
        sets.append("retry_count = retry_count + 1")

    vals.append(task_id)
    cur = conn.execute(
        f"UPDATE tasks SET {', '.join(sets)} WHERE task_id = ?", vals,
    )
    conn.commit()
    return cur.rowcount > 0


def list_tasks_by_user(
    conn: sqlite3.Connection,
    user_id: str,
    *,
    status: str | None = None,
    limit: int = 20,
    offset: int = 0,
) -> tuple[list[Task], int]:
    where = "WHERE user_id = ?"
    params: list = [user_id]
    if status:
        where += " AND status = ?"
        params.append(status)

    total = conn.execute(
        f"SELECT COUNT(*) FROM tasks {where}", params,
    ).fetchone()[0]

    rows = conn.execute(
        f"SELECT * FROM tasks {where} ORDER BY created_at DESC LIMIT ? OFFSET ?",
        [*params, limit, offset],
    ).fetchall()
    return [_row_to_task(r) for r in rows], total


def list_tasks_by_status(
    conn: sqlite3.Connection, status: str, *, limit: int = 50,
) -> list[Task]:
    rows = conn.execute(
        "SELECT * FROM tasks WHERE status = ? ORDER BY priority ASC, created_at ASC LIMIT ?",
        (status, limit),
    ).fetchall()
    return [_row_to_task(r) for r in rows]


def count_active_tasks_for_user(conn: sqlite3.Connection, user_id: str) -> int:
    active = (TaskStatus.QUEUED.value, TaskStatus.ASSIGNED.value, TaskStatus.PROCESSING.value)
    row = conn.execute(
        "SELECT COUNT(*) FROM tasks WHERE user_id = ? AND status IN (?, ?, ?)",
        (user_id, *active),
    ).fetchone()
    return row[0]


# --- Atomic task assignment ---

def assign_next_task(
    conn: sqlite3.Connection,
    worker_id: str,
    capabilities: list[str],
    worker_profile_rank: int,
) -> Task | None:
    if not capabilities:
        return None

    placeholders = ",".join("?" for _ in capabilities)
    now = _now_iso()

    row = conn.execute(
        f"""
        UPDATE tasks
        SET status = 'assigned', worker_id = ?, assigned_at = ?, updated_at = ?
        WHERE task_id = (
            SELECT t.task_id FROM tasks t
            WHERE t.status = 'queued'
              AND t.type IN ({placeholders})
              AND (
                  t.resource_requirement IS NULL
                  OR json_extract(t.resource_requirement, '$.min_profile_rank') <= ?
              )
            ORDER BY t.priority ASC, t.created_at ASC
            LIMIT 1
        )
        RETURNING *
        """,
        (worker_id, now, now, *capabilities, worker_profile_rank),
    ).fetchone()
    conn.commit()

    if row is None:
        return None
    return _row_to_task(row)


# --- Workers CRUD ---

def upsert_worker(conn: sqlite3.Connection, worker: Worker) -> None:
    now = _now_iso()
    conn.execute(
        """INSERT INTO workers
           (worker_id, resource_profile, capabilities, max_concurrent_tasks,
            available_slots, hardware, status, last_heartbeat, registered_at, active_tasks)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT(worker_id) DO UPDATE SET
            resource_profile = excluded.resource_profile,
            capabilities = excluded.capabilities,
            max_concurrent_tasks = excluded.max_concurrent_tasks,
            available_slots = excluded.available_slots,
            hardware = excluded.hardware,
            status = 'idle',
            last_heartbeat = excluded.last_heartbeat,
            active_tasks = excluded.active_tasks
        """,
        (
            worker.worker_id, worker.resource_profile,
            json.dumps(worker.capabilities), worker.max_concurrent_tasks,
            worker.available_slots,
            json.dumps(worker.hardware.model_dump()) if worker.hardware else None,
            worker.status.value, now, now,
            json.dumps(worker.active_tasks),
        ),
    )
    conn.commit()


def update_worker_heartbeat(
    conn: sqlite3.Connection,
    worker_id: str,
    available_slots: int,
    active_tasks: list[str],
    memory_usage: float = 0.0,
    gpu_usage: float = 0.0,
    status: str | None = None,
) -> bool:
    now = _now_iso()
    if status is None:
        status = "idle" if available_slots > 0 else "busy"
    cur = conn.execute(
        """UPDATE workers SET
           last_heartbeat = ?, available_slots = ?, status = ?,
           memory_usage = ?, gpu_usage = ?, active_tasks = ?
           WHERE worker_id = ?""",
        (now, available_slots, status, memory_usage, gpu_usage,
         json.dumps(active_tasks), worker_id),
    )
    conn.commit()
    return cur.rowcount > 0


def get_worker(conn: sqlite3.Connection, worker_id: str) -> Worker | None:
    row = conn.execute("SELECT * FROM workers WHERE worker_id = ?", (worker_id,)).fetchone()
    if row is None:
        return None
    return _row_to_worker(row)


def list_workers(conn: sqlite3.Connection, *, status: str | None = None) -> list[Worker]:
    if status:
        rows = conn.execute("SELECT * FROM workers WHERE status = ?", (status,)).fetchall()
    else:
        rows = conn.execute("SELECT * FROM workers").fetchall()
    return [_row_to_worker(r) for r in rows]


def mark_worker_offline(conn: sqlite3.Connection, worker_id: str) -> None:
    conn.execute(
        "UPDATE workers SET status = 'offline', available_slots = 0 WHERE worker_id = ?",
        (worker_id,),
    )
    conn.commit()


# --- Row converters ---

def _row_to_task(row: sqlite3.Row) -> Task:
    return Task(
        task_id=row["task_id"],
        type=row["type"],
        user_id=row["user_id"],
        status=TaskStatus(row["status"]),
        priority=row["priority"],
        params=json.loads(row["params"]) if row["params"] else {},
        result=json.loads(row["result"]) if row["result"] else None,
        error=row["error"],
        progress=row["progress"] or 0.0,
        step=row["step"],
        worker_id=row["worker_id"],
        resource_requirement=json.loads(row["resource_requirement"]) if row["resource_requirement"] else None,
        created_at=datetime.fromisoformat(row["created_at"]) if row["created_at"] else None,
        assigned_at=datetime.fromisoformat(row["assigned_at"]) if row["assigned_at"] else None,
        completed_at=datetime.fromisoformat(row["completed_at"]) if row["completed_at"] else None,
        updated_at=datetime.fromisoformat(row["updated_at"]) if row["updated_at"] else None,
        retry_count=row["retry_count"] or 0,
        max_retries=row["max_retries"] or 3,
    )


def _row_to_worker(row: sqlite3.Row) -> Worker:
    from hemory_vault.scheduler.models import HardwareInfo
    hw = json.loads(row["hardware"]) if row["hardware"] else {}
    return Worker(
        worker_id=row["worker_id"],
        resource_profile=row["resource_profile"],
        capabilities=json.loads(row["capabilities"]) if row["capabilities"] else [],
        max_concurrent_tasks=row["max_concurrent_tasks"],
        available_slots=row["available_slots"],
        hardware=HardwareInfo(**hw) if hw else HardwareInfo(),
        status=WorkerStatus(row["status"]),
        last_heartbeat=datetime.fromisoformat(row["last_heartbeat"]) if row["last_heartbeat"] else None,
        registered_at=datetime.fromisoformat(row["registered_at"]) if row["registered_at"] else None,
        memory_usage=row["memory_usage"] or 0.0,
        gpu_usage=row["gpu_usage"] or 0.0,
        active_tasks=json.loads(row["active_tasks"]) if row["active_tasks"] else [],
    )
