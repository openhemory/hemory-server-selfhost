"""Orchestrator database operations (SQLite jobs.db)."""

from __future__ import annotations

import json
import logging
import sqlite3
from datetime import datetime, timezone
from pathlib import Path

from hemory_vault.orchestrator.models import (
    Artifact,
    Attempt,
    AttemptStatus,
    HardwareInfo,
    Job,
    JobStatus,
    JobStep,
    StepStatus,
    Worker,
    WorkerStatus,
)

logger = logging.getLogger(__name__)

_SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS jobs (
    job_id TEXT PRIMARY KEY,
    type TEXT NOT NULL,
    user_id TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'pending',
    priority INTEGER NOT NULL DEFAULT 50,
    params TEXT NOT NULL DEFAULT '{}',
    result_uri TEXT,
    error TEXT,
    progress REAL DEFAULT 0.0,
    created_at TEXT NOT NULL,
    started_at TEXT,
    completed_at TEXT
);
CREATE INDEX IF NOT EXISTS idx_jobs_user ON jobs(user_id);
CREATE INDEX IF NOT EXISTS idx_jobs_status ON jobs(status);

CREATE TABLE IF NOT EXISTS job_steps (
    step_id TEXT PRIMARY KEY,
    job_id TEXT NOT NULL REFERENCES jobs(job_id),
    type TEXT NOT NULL,
    name TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'queued',
    params TEXT,
    depends_on TEXT,
    worker_id TEXT,
    progress REAL DEFAULT 0.0,
    created_at TEXT NOT NULL,
    leased_at TEXT,
    completed_at TEXT,
    retry_count INTEGER DEFAULT 0,
    max_retries INTEGER DEFAULT 3,
    shard_index INTEGER,
    shard_total INTEGER,
    trigger_mode TEXT DEFAULT 'auto'
);
CREATE INDEX IF NOT EXISTS idx_steps_job ON job_steps(job_id);
CREATE INDEX IF NOT EXISTS idx_steps_status ON job_steps(status);
CREATE INDEX IF NOT EXISTS idx_steps_lease ON job_steps(status, type, created_at);

CREATE TABLE IF NOT EXISTS artifacts (
    artifact_id TEXT PRIMARY KEY,
    step_id TEXT NOT NULL REFERENCES job_steps(step_id),
    job_id TEXT NOT NULL REFERENCES jobs(job_id),
    name TEXT NOT NULL,
    uri TEXT NOT NULL,
    content_hash TEXT,
    size_bytes INTEGER,
    created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_artifacts_step ON artifacts(step_id);

CREATE TABLE IF NOT EXISTS attempts (
    attempt_id TEXT PRIMARY KEY,
    step_id TEXT NOT NULL REFERENCES job_steps(step_id),
    worker_id TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'running',
    started_at TEXT NOT NULL,
    completed_at TEXT,
    error TEXT
);
CREATE INDEX IF NOT EXISTS idx_attempts_step ON attempts(step_id);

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
    active_steps TEXT DEFAULT '[]'
);
CREATE INDEX IF NOT EXISTS idx_workers_status ON workers(status);
"""


def _now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def init_jobs_db(db_path: Path) -> sqlite3.Connection:
    db_path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(db_path), check_same_thread=False)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA journal_mode=WAL")
    conn.execute("PRAGMA busy_timeout=5000")
    conn.executescript(_SCHEMA_SQL)
    _migrate_schema(conn)
    conn.commit()
    logger.info("Jobs DB initialized: %s", db_path)
    return conn


def _migrate_schema(conn: sqlite3.Connection) -> None:
    """Add columns that may be missing from older databases."""
    cols = {
        row[1]
        for row in conn.execute("PRAGMA table_info(job_steps)").fetchall()
    }
    migrations: list[tuple[str, str]] = [
        ("shard_index", "ALTER TABLE job_steps ADD COLUMN shard_index INTEGER"),
        ("shard_total", "ALTER TABLE job_steps ADD COLUMN shard_total INTEGER"),
        ("trigger_mode", "ALTER TABLE job_steps ADD COLUMN trigger_mode TEXT DEFAULT 'auto'"),
    ]
    for col_name, ddl in migrations:
        if col_name not in cols:
            conn.execute(ddl)
            logger.info("Migrated job_steps: added column %s", col_name)


# --- Jobs CRUD ---

def insert_job(conn: sqlite3.Connection, job: Job) -> None:
    now = _now_iso()
    conn.execute(
        """INSERT INTO jobs
           (job_id, type, user_id, status, priority, params, created_at)
           VALUES (?, ?, ?, ?, ?, ?, ?)""",
        (
            job.job_id, job.type, job.user_id, job.status.value,
            job.priority, json.dumps(job.params),
            job.created_at.isoformat() if job.created_at else now,
        ),
    )
    conn.commit()


def get_job(conn: sqlite3.Connection, job_id: str) -> Job | None:
    row = conn.execute("SELECT * FROM jobs WHERE job_id = ?", (job_id,)).fetchone()
    if row is None:
        return None
    return _row_to_job(row)


def update_job_status(
    conn: sqlite3.Connection,
    job_id: str,
    status: JobStatus,
    *,
    progress: float | None = None,
    result_uri: str | None = None,
    error: str | None = None,
) -> bool:
    now = _now_iso()
    sets: list[str] = ["status = ?"]
    vals: list = [status.value]

    if progress is not None:
        sets.append("progress = ?")
        vals.append(progress)
    if result_uri is not None:
        sets.append("result_uri = ?")
        vals.append(result_uri)
    if error is not None:
        sets.append("error = ?")
        vals.append(error)
    if status == JobStatus.RUNNING:
        sets.append("started_at = COALESCE(started_at, ?)")
        vals.append(now)
    if status in (JobStatus.SUCCEEDED, JobStatus.FAILED, JobStatus.CANCELED):
        sets.append("completed_at = ?")
        vals.append(now)

    vals.append(job_id)
    cur = conn.execute(
        f"UPDATE jobs SET {', '.join(sets)} WHERE job_id = ?", vals,
    )
    conn.commit()
    return cur.rowcount > 0


def list_jobs_by_user(
    conn: sqlite3.Connection,
    user_id: str,
    *,
    status: str | None = None,
    limit: int = 20,
    offset: int = 0,
) -> tuple[list[Job], int]:
    where = "WHERE user_id = ?"
    params: list = [user_id]
    if status:
        where += " AND status = ?"
        params.append(status)

    total = conn.execute(
        f"SELECT COUNT(*) FROM jobs {where}", params,
    ).fetchone()[0]

    rows = conn.execute(
        f"SELECT * FROM jobs {where} ORDER BY created_at DESC LIMIT ? OFFSET ?",
        [*params, limit, offset],
    ).fetchall()
    return [_row_to_job(r) for r in rows], total


def count_active_jobs_for_user(conn: sqlite3.Connection, user_id: str) -> int:
    active = (JobStatus.PENDING.value, JobStatus.RUNNING.value)
    row = conn.execute(
        "SELECT COUNT(*) FROM jobs WHERE user_id = ? AND status IN (?, ?)",
        (user_id, *active),
    ).fetchone()
    return row[0]


# --- JobSteps CRUD ---

def insert_step(conn: sqlite3.Connection, step: JobStep) -> None:
    now = _now_iso()
    conn.execute(
        """INSERT INTO job_steps
           (step_id, job_id, type, name, status, params, depends_on,
            created_at, max_retries, shard_index, shard_total, trigger_mode)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
        (
            step.step_id, step.job_id, step.type, step.name,
            step.status.value,
            json.dumps(step.params) if step.params else None,
            json.dumps(step.depends_on) if step.depends_on else None,
            step.created_at.isoformat() if step.created_at else now,
            step.max_retries,
            step.shard_index, step.shard_total,
            step.trigger_mode,
        ),
    )
    conn.commit()


def insert_steps_batch(conn: sqlite3.Connection, steps: list[JobStep]) -> None:
    """Insert multiple steps in a single transaction."""
    now = _now_iso()
    conn.executemany(
        """INSERT INTO job_steps
           (step_id, job_id, type, name, status, params, depends_on,
            created_at, max_retries, shard_index, shard_total, trigger_mode)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
        [
            (
                s.step_id, s.job_id, s.type, s.name,
                s.status.value,
                json.dumps(s.params) if s.params else None,
                json.dumps(s.depends_on) if s.depends_on else None,
                s.created_at.isoformat() if s.created_at else now,
                s.max_retries, s.shard_index, s.shard_total,
                s.trigger_mode,
            )
            for s in steps
        ],
    )
    conn.commit()


def get_step(conn: sqlite3.Connection, step_id: str) -> JobStep | None:
    row = conn.execute(
        "SELECT * FROM job_steps WHERE step_id = ?", (step_id,),
    ).fetchone()
    if row is None:
        return None
    return _row_to_step(row)


def update_step_status(
    conn: sqlite3.Connection,
    step_id: str,
    status: StepStatus,
    *,
    worker_id: str | None = None,
    progress: float | None = None,
    increment_retry: bool = False,
    expected_status: StepStatus | None = None,
) -> bool:
    now = _now_iso()
    sets: list[str] = ["status = ?"]
    vals: list = [status.value]

    if worker_id is not None:
        sets.append("worker_id = ?")
        vals.append(worker_id if worker_id else None)
    if progress is not None:
        sets.append("progress = ?")
        vals.append(progress)
    if status in (StepStatus.LEASED, StepStatus.RUNNING):
        sets.append("leased_at = ?")
        vals.append(now)
    elif status == StepStatus.QUEUED:
        sets.append("leased_at = NULL")
    if status in (StepStatus.SUCCEEDED, StepStatus.FAILED, StepStatus.CANCELED):
        sets.append("completed_at = ?")
        vals.append(now)
    if increment_retry:
        sets.append("retry_count = retry_count + 1")

    where = "step_id = ?"
    vals.append(step_id)
    if expected_status is not None:
        where += " AND status = ?"
        vals.append(expected_status.value)

    cur = conn.execute(
        f"UPDATE job_steps SET {', '.join(sets)} WHERE {where}", vals,
    )
    conn.commit()
    return cur.rowcount > 0


def list_steps_by_job(conn: sqlite3.Connection, job_id: str) -> list[JobStep]:
    rows = conn.execute(
        "SELECT * FROM job_steps WHERE job_id = ? ORDER BY created_at ASC",
        (job_id,),
    ).fetchall()
    return [_row_to_step(r) for r in rows]


def list_steps_by_status(
    conn: sqlite3.Connection, status: str, *, limit: int = 50,
) -> list[JobStep]:
    rows = conn.execute(
        "SELECT * FROM job_steps WHERE status = ? ORDER BY created_at ASC LIMIT ?",
        (status, limit),
    ).fetchall()
    return [_row_to_step(r) for r in rows]


def lease_next_step(
    conn: sqlite3.Connection,
    worker_id: str,
    capabilities: list[str],
    worker_profile_rank: int,
) -> JobStep | None:
    """Atomic lease: SELECT + UPDATE in one statement.

    Filters by worker_profile_rank so a CPU-only worker cannot lease
    steps that require a higher resource profile (e.g. gpu-medium).
    """
    if not capabilities:
        return None

    from hemory_vault.orchestrator.profiles import STEP_TYPE_REGISTRY, profile_rank as _pr

    # Build per-type min_profile_rank mapping for SQL
    # Only keep capabilities where worker meets min_profile requirement
    eligible_caps = []
    for cap in capabilities:
        cfg = STEP_TYPE_REGISTRY.get(cap)
        if cfg is None:
            eligible_caps.append(cap)
            continue
        min_rank = _pr(cfg.min_profile)
        if worker_profile_rank >= min_rank:
            eligible_caps.append(cap)

    if not eligible_caps:
        return None

    placeholders = ",".join("?" for _ in eligible_caps)
    now = _now_iso()

    row = conn.execute(
        f"""
        UPDATE job_steps
        SET status = 'leased', worker_id = ?, leased_at = ?
        WHERE step_id = (
            SELECT s.step_id FROM job_steps s
            JOIN jobs j ON j.job_id = s.job_id
            WHERE s.status = 'queued'
              AND j.status IN ('pending', 'running')
              AND s.type IN ({placeholders})
              AND COALESCE(json_extract(s.params, '$._placeholder'), 0) != 1
              AND NOT EXISTS (
                  SELECT 1 FROM job_steps dep
                  WHERE dep.step_id IN (
                      SELECT value FROM json_each(COALESCE(s.depends_on, '[]'))
                  )
                  AND dep.status != 'succeeded'
              )
            ORDER BY j.priority ASC, s.created_at ASC
            LIMIT 1
        )
        RETURNING *
        """,
        (worker_id, now, *eligible_caps),
    ).fetchone()
    conn.commit()

    if row is None:
        return None
    return _row_to_step(row)


def complete_step_atomic(
    conn: sqlite3.Connection,
    step_id: str,
    job_id: str,
    worker_id: str,
    artifacts: list[Artifact],
) -> bool:
    """Atomically: update step status + insert artifacts + close attempt."""
    now = _now_iso()
    try:
        # Step → SUCCEEDED (only if still owned by this worker and in active state)
        cur = conn.execute(
            "UPDATE job_steps SET status = 'succeeded', progress = 1.0, completed_at = ? "
            "WHERE step_id = ? AND worker_id = ? AND status IN ('leased', 'running')",
            (now, step_id, worker_id),
        )
        if cur.rowcount == 0:
            conn.rollback()
            return False

        # Insert artifacts
        for a in artifacts:
            conn.execute(
                """INSERT INTO artifacts
                   (artifact_id, step_id, job_id, name, uri, content_hash, size_bytes, created_at)
                   VALUES (?, ?, ?, ?, ?, ?, ?, ?)""",
                (
                    a.artifact_id, a.step_id, a.job_id,
                    a.name, a.uri, a.content_hash, a.size_bytes,
                    a.created_at.isoformat() if a.created_at else now,
                ),
            )

        # Close running attempt for this worker
        conn.execute(
            "UPDATE attempts SET status = 'succeeded', completed_at = ? "
            "WHERE step_id = ? AND worker_id = ? AND status = 'running'",
            (now, step_id, worker_id),
        )

        conn.commit()
        return True
    except Exception:
        conn.rollback()
        raise


# --- Artifacts CRUD ---

def insert_artifact(conn: sqlite3.Connection, artifact: Artifact) -> None:
    now = _now_iso()
    conn.execute(
        """INSERT INTO artifacts
           (artifact_id, step_id, job_id, name, uri, content_hash, size_bytes, created_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?)""",
        (
            artifact.artifact_id, artifact.step_id, artifact.job_id,
            artifact.name, artifact.uri, artifact.content_hash,
            artifact.size_bytes,
            artifact.created_at.isoformat() if artifact.created_at else now,
        ),
    )
    conn.commit()


def get_artifacts_by_step(conn: sqlite3.Connection, step_id: str) -> list[Artifact]:
    rows = conn.execute(
        "SELECT * FROM artifacts WHERE step_id = ? ORDER BY created_at ASC",
        (step_id,),
    ).fetchall()
    return [_row_to_artifact(r) for r in rows]


def get_artifacts_by_job(conn: sqlite3.Connection, job_id: str) -> list[Artifact]:
    rows = conn.execute(
        "SELECT * FROM artifacts WHERE job_id = ? ORDER BY created_at ASC",
        (job_id,),
    ).fetchall()
    return [_row_to_artifact(r) for r in rows]


# --- Attempts CRUD ---

def insert_attempt(conn: sqlite3.Connection, attempt: Attempt) -> None:
    now = _now_iso()
    conn.execute(
        """INSERT INTO attempts
           (attempt_id, step_id, worker_id, status, started_at)
           VALUES (?, ?, ?, ?, ?)""",
        (
            attempt.attempt_id, attempt.step_id, attempt.worker_id,
            attempt.status.value,
            attempt.started_at.isoformat() if attempt.started_at else now,
        ),
    )
    conn.commit()


def update_attempt(
    conn: sqlite3.Connection,
    attempt_id: str,
    status: AttemptStatus,
    *,
    error: str | None = None,
) -> bool:
    now = _now_iso()
    sets: list[str] = ["status = ?", "completed_at = ?"]
    vals: list = [status.value, now]
    if error is not None:
        sets.append("error = ?")
        vals.append(error)
    vals.append(attempt_id)
    cur = conn.execute(
        f"UPDATE attempts SET {', '.join(sets)} WHERE attempt_id = ?", vals,
    )
    conn.commit()
    return cur.rowcount > 0


def list_attempts_by_step(conn: sqlite3.Connection, step_id: str) -> list[Attempt]:
    rows = conn.execute(
        "SELECT * FROM attempts WHERE step_id = ? ORDER BY started_at ASC",
        (step_id,),
    ).fetchall()
    return [_row_to_attempt(r) for r in rows]


# --- Workers CRUD ---

def upsert_worker(conn: sqlite3.Connection, worker: Worker) -> None:
    now = _now_iso()
    conn.execute(
        """INSERT INTO workers
           (worker_id, resource_profile, capabilities, max_concurrent_tasks,
            available_slots, hardware, status, last_heartbeat, registered_at, active_steps)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT(worker_id) DO UPDATE SET
            resource_profile = excluded.resource_profile,
            capabilities = excluded.capabilities,
            max_concurrent_tasks = excluded.max_concurrent_tasks,
            available_slots = excluded.available_slots,
            hardware = excluded.hardware,
            status = 'idle',
            last_heartbeat = excluded.last_heartbeat,
            active_steps = excluded.active_steps
        """,
        (
            worker.worker_id, worker.resource_profile,
            json.dumps(worker.capabilities), worker.max_concurrent_tasks,
            worker.available_slots,
            json.dumps(worker.hardware.model_dump()) if worker.hardware else None,
            worker.status.value, now, now,
            json.dumps(worker.active_steps),
        ),
    )
    conn.commit()


def update_worker_heartbeat(
    conn: sqlite3.Connection,
    worker_id: str,
    available_slots: int,
    active_steps: list[str],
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
           memory_usage = ?, gpu_usage = ?, active_steps = ?
           WHERE worker_id = ?""",
        (now, available_slots, status, memory_usage, gpu_usage,
         json.dumps(active_steps), worker_id),
    )
    conn.commit()
    return cur.rowcount > 0


def get_worker(conn: sqlite3.Connection, worker_id: str) -> Worker | None:
    row = conn.execute(
        "SELECT * FROM workers WHERE worker_id = ?", (worker_id,),
    ).fetchone()
    if row is None:
        return None
    return _row_to_worker(row)


def list_workers(conn: sqlite3.Connection, *, status: str | None = None) -> list[Worker]:
    if status:
        rows = conn.execute(
            "SELECT * FROM workers WHERE status = ?", (status,),
        ).fetchall()
    else:
        rows = conn.execute("SELECT * FROM workers").fetchall()
    return [_row_to_worker(r) for r in rows]


def mark_worker_offline(conn: sqlite3.Connection, worker_id: str) -> None:
    conn.execute(
        "UPDATE workers SET status = 'offline', available_slots = 0 WHERE worker_id = ?",
        (worker_id,),
    )
    conn.commit()


def delete_worker(conn: sqlite3.Connection, worker_id: str) -> bool:
    cur = conn.execute("DELETE FROM workers WHERE worker_id = ?", (worker_id,))
    conn.commit()
    return cur.rowcount > 0


# --- Row converters ---

def _row_to_job(row: sqlite3.Row) -> Job:
    return Job(
        job_id=row["job_id"],
        type=row["type"],
        user_id=row["user_id"],
        status=JobStatus(row["status"]),
        priority=row["priority"],
        params=json.loads(row["params"]) if row["params"] else {},
        result_uri=row["result_uri"],
        error=row["error"],
        progress=row["progress"] or 0.0,
        created_at=datetime.fromisoformat(row["created_at"]) if row["created_at"] else None,
        started_at=datetime.fromisoformat(row["started_at"]) if row["started_at"] else None,
        completed_at=datetime.fromisoformat(row["completed_at"]) if row["completed_at"] else None,
    )


def _row_to_step(row: sqlite3.Row) -> JobStep:
    return JobStep(
        step_id=row["step_id"],
        job_id=row["job_id"],
        type=row["type"],
        name=row["name"],
        status=StepStatus(row["status"]),
        params=json.loads(row["params"]) if row["params"] else None,
        depends_on=json.loads(row["depends_on"]) if row["depends_on"] else [],
        worker_id=row["worker_id"],
        progress=row["progress"] or 0.0,
        created_at=datetime.fromisoformat(row["created_at"]) if row["created_at"] else None,
        leased_at=datetime.fromisoformat(row["leased_at"]) if row["leased_at"] else None,
        completed_at=datetime.fromisoformat(row["completed_at"]) if row["completed_at"] else None,
        retry_count=row["retry_count"] or 0,
        max_retries=row["max_retries"] or 3,
        shard_index=row["shard_index"],
        shard_total=row["shard_total"],
        trigger_mode=row["trigger_mode"] if "trigger_mode" in row.keys() else "auto",
    )


def _row_to_artifact(row: sqlite3.Row) -> Artifact:
    return Artifact(
        artifact_id=row["artifact_id"],
        step_id=row["step_id"],
        job_id=row["job_id"],
        name=row["name"],
        uri=row["uri"],
        content_hash=row["content_hash"],
        size_bytes=row["size_bytes"],
        created_at=datetime.fromisoformat(row["created_at"]) if row["created_at"] else None,
    )


def _row_to_attempt(row: sqlite3.Row) -> Attempt:
    return Attempt(
        attempt_id=row["attempt_id"],
        step_id=row["step_id"],
        worker_id=row["worker_id"],
        status=AttemptStatus(row["status"]),
        started_at=datetime.fromisoformat(row["started_at"]) if row["started_at"] else None,
        completed_at=datetime.fromisoformat(row["completed_at"]) if row["completed_at"] else None,
        error=row["error"],
    )


def _row_to_worker(row: sqlite3.Row) -> Worker:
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
        active_steps=json.loads(row["active_steps"]) if row["active_steps"] else [],
    )
