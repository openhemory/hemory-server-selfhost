## Why

当前 Vault 同时承担 API 网关、任务调度、文件中转三重职责，导致：

1. **I/O 放大**：Worker 通过 Vault HTTP 拉/传大文件，所有音频数据经 Vault 中转，出入网带宽成为瓶颈。
2. **长任务不透明**：多步骤任务（VAD → 分段 → ASR → 合并 → 声纹）缺少统一状态机，客户端只能粗粒度轮询。
3. **外部云无保护**：Azure ASR 等外部服务并发调用缺少限流、重试、熔断。
4. **失败恢复粗糙**：任务失败后整体重跑，无法只重跑失败片段。
5. **扩展受限**：调度逻辑与 Vault 进程耦合，Worker 无法直接访问存储。

本 change 采用"控制面/数据面分离 + Artifact 引用传递 + DAG 编排 + 分段并发 + 强容错"架构，分阶段落地。

## 架构模型

```text
Client (iOS / Watch / MCP)
  │
  │  POST /api/jobs              ← 创建任务
  │  GET  /api/jobs/{id}         ← 状态/进度/结果
  │  POST /api/jobs/{id}/cancel  ← 取消
  ▼
┌──────────────────────────────────────────────────────┐
│                    Vault（控制面）                      │
│                                                       │
│  ┌──────────────┐    ┌─────────────────────────────┐ │
│  │  Job API      │    │   Orchestrator              │ │
│  │  (JWT auth)   │    │                             │ │
│  │  创建/查询/取消│    │  DAG 引擎 + 状态机          │ │
│  └──────────────┘    │  步骤调度 + 并发控制          │ │
│                       │  重试/补偿/熔断              │ │
│                       └──────────┬──────────────────┘ │
│                                  │                    │
│  ┌───────────────────────────────▼──────────────────┐ │
│  │           Internal Worker API                     │ │
│  │  POST /internal/workers/register                  │ │
│  │  POST /internal/workers/{id}/heartbeat            │ │
│  │  GET  /internal/steps/lease                       │ │
│  │  POST /internal/steps/{id}/progress               │ │
│  │  POST /internal/steps/{id}/complete               │ │
│  │  POST /internal/steps/{id}/fail                   │ │
│  └───────────────────────────────────────────────────┘ │
└──────────────────────────────────────────────────────┘
         │ lease step                    ▲ complete/fail
         ▼                               │
   ┌───────────┐                  ┌───────────┐
   │ Worker A  │ ──直读直写──→    │  Storage   │
   │ gpu-large │                  │ fs:// now  │
   │ slots: 2  │                  │ s3:// next │
   └───────────┘                  └───────────┘
         │
         ▼
   ┌───────────┐
   │ Azure ASR │  ← 令牌桶限流 + 熔断
   │ 等外部云   │
   └───────────┘
```

**关键变化**：Worker 直读直写存储，Vault 只传元数据和 artifact_uri，不再中转二进制文件。

## What Changes

### 1. 任务模型（Job → Step → Artifact）

从扁平 task 升级为分层模型：

| 概念 | 说明 |
|------|------|
| `job` | 用户视角任务（如"转写这段音频"） |
| `job_step` | DAG 节点（VAD、分段 ASR、合并等），可 fan-out/fan-in |
| `artifact` | 每步产物引用（`fs://...` 或 `s3://...`），步骤间仅传 URI |
| `attempt` | 步骤的重试记录 |

状态机：
```
Job:      PENDING → RUNNING → SUCCEEDED / FAILED / CANCELED
Step:     QUEUED → LEASED → RUNNING → SUCCEEDED / FAILED
Attempt:  RUNNING → SUCCEEDED / FAILED
```

### 2. 标准流程（音频并发转写）

```
job: transcribe audio
  │
  ├─ step 1: preprocess (VAD)
  │    input:  artifact_uri = fs://vault_data/{user}/audio/.../raw.aac
  │    output: artifact_uri = fs://vault_data/{user}/audio/.../segments.json
  │
  ├─ step 2: fan-out ASR (N 个并发分段)
  │    step 2.1: asr_segment_0  → artifact: segment_0.srt
  │    step 2.2: asr_segment_1  → artifact: segment_1.srt
  │    ...
  │    step 2.N: asr_segment_N  → artifact: segment_N.srt
  │
  ├─ step 3: fan-in merge
  │    input:  [segment_0.srt, ..., segment_N.srt]
  │    output: artifact_uri = fs://.../{base_name}.srt
  │
  └─ step 4: voiceprint (可选)
       input:  raw audio artifact_uri
       output: voiceprint embedding
```

失败只重跑失败片段（step 2.3 失败 → 只重跑 2.3），不影响已成功的分段。

### 3. Client-Facing API（JWT 认证）

```python
# 创建任务
POST /api/jobs
Authorization: Bearer <jwt>
Body: {
    "type": "transcription",
    "params": {"base_name": "20260226_140000"},
    "priority": "normal"
}
→ 202 {
    "job_id": "...",
    "status": "pending",
    "poll_url": "/api/jobs/{job_id}"
}

# 查询任务状态（含步骤级进度）
GET /api/jobs/{job_id}
→ 200 {
    "job_id": "...",
    "type": "transcription",
    "status": "running",
    "progress": 0.65,
    "current_step": "asr_segment",
    "steps": [
        {"name": "preprocess", "status": "succeeded"},
        {"name": "asr_segment", "status": "running", "progress": "3/5"},
        {"name": "merge", "status": "queued"},
        {"name": "voiceprint", "status": "queued"}
    ],
    "created_at": "...",
    "error": null,
    "result_uri": null
}

# 查询用户任务列表
GET /api/jobs?status=running&limit=20
→ 200 {"jobs": [...], "total": 5}

# 取消任务（停止后续步骤，保留已产物）
POST /api/jobs/{job_id}/cancel
→ 200 {"status": "canceled"}
```

### 4. Internal Worker API（共享密钥认证）

```python
# Worker 注册
POST /internal/workers/register
X-Ingest-Secret: <shared_secret>
Body: {
    "worker_id": "worker-mac-mini-01",
    "resource_profile": "gpu-medium",
    "capabilities": ["preprocess", "asr_segment", "voiceprint"],
    "max_concurrent_tasks": 3,
    "hardware": {"gpu_model": "Apple M2", "cpu_cores": 8, "ram_mb": 16384}
}

# Worker 心跳
POST /internal/workers/{worker_id}/heartbeat
Body: {
    "available_slots": 1,
    "active_steps": ["step-uuid-1", "step-uuid-2"],
    "memory_usage": 0.65,
    "gpu_usage": 0.80
}

# 领取步骤（Pull 模式）
GET /internal/steps/lease?worker_id=xxx&capabilities=asr_segment,preprocess
→ 200 {
    "step_id": "...",
    "job_id": "...",
    "type": "asr_segment",
    "params": {"segment_index": 3},
    "input_artifacts": [
        {"name": "audio_segment", "uri": "fs://vault_data/user123/audio/.../seg_3.aac"}
    ]
}
→ 204 No Content

# 上报进度
POST /internal/steps/{step_id}/progress
Body: {"worker_id": "...", "progress": 0.65, "message": "transcribing..."}

# 步骤完成
POST /internal/steps/{step_id}/complete
Body: {
    "worker_id": "...",
    "output_artifacts": [
        {"name": "transcript", "uri": "fs://vault_data/user123/audio/.../seg_3.srt"}
    ]
}

# 步骤失败
POST /internal/steps/{step_id}/fail
Body: {"worker_id": "...", "error": "Azure ASR 429", "retryable": true}
```

### 5. Artifact URI 与存储抽象

统一 URI 规范，Worker 直读直写：

| 阶段 | URI 格式 | 说明 |
|------|----------|------|
| Phase 1 | `fs:///vault_data/{user}/audio/...` | 共享文件存储挂载 |
| Phase 2 | `s3://hemory-vault/{user}/audio/...` | S3 兼容对象存储 |

Worker 通过 `StorageClient` 抽象层访问，按 URI scheme 自动路由：
```python
class StorageClient:
    def read(self, uri: str) -> bytes: ...
    def write(self, uri: str, data: bytes) -> str: ...
    def exists(self, uri: str) -> bool: ...
```

Worker 增加本地缓存（按内容哈希），减少重复下载。

### 6. 外部云保护

对 Azure ASR 等外部服务：
- 令牌桶限流（per-provider 并发上限）
- 熔断器（连续失败 N 次后暂停调用，冷却后半开探测）
- 指数退避重试（429/5xx 自动重试）
- 慢任务隔离队列与超时切断

### 7. 持久化（SQLite jobs.db）

```sql
CREATE TABLE jobs (
    job_id TEXT PRIMARY KEY,
    type TEXT NOT NULL,
    user_id TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'pending',
    priority INTEGER NOT NULL DEFAULT 50,
    params TEXT NOT NULL,           -- JSON
    result_uri TEXT,
    error TEXT,
    progress REAL DEFAULT 0.0,
    created_at TEXT NOT NULL,
    started_at TEXT,
    completed_at TEXT
);

CREATE TABLE job_steps (
    step_id TEXT PRIMARY KEY,
    job_id TEXT NOT NULL REFERENCES jobs(job_id),
    type TEXT NOT NULL,
    name TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'queued',
    params TEXT,                    -- JSON
    depends_on TEXT,                -- JSON array of step_ids
    worker_id TEXT,
    progress REAL DEFAULT 0.0,
    created_at TEXT NOT NULL,
    leased_at TEXT,
    completed_at TEXT,
    retry_count INTEGER DEFAULT 0,
    max_retries INTEGER DEFAULT 3,
    shard_index INTEGER,            -- fan-out 分片索引
    shard_total INTEGER             -- fan-out 分片总数
);

CREATE TABLE artifacts (
    artifact_id TEXT PRIMARY KEY,
    step_id TEXT NOT NULL REFERENCES job_steps(step_id),
    job_id TEXT NOT NULL REFERENCES jobs(job_id),
    name TEXT NOT NULL,
    uri TEXT NOT NULL,               -- fs://... 或 s3://...
    content_hash TEXT,
    size_bytes INTEGER,
    created_at TEXT NOT NULL
);

CREATE TABLE attempts (
    attempt_id TEXT PRIMARY KEY,
    step_id TEXT NOT NULL REFERENCES job_steps(step_id),
    worker_id TEXT NOT NULL,
    status TEXT NOT NULL,
    started_at TEXT NOT NULL,
    completed_at TEXT,
    error TEXT
);

CREATE TABLE workers (
    worker_id TEXT PRIMARY KEY,
    resource_profile TEXT NOT NULL,
    capabilities TEXT NOT NULL,      -- JSON array
    max_concurrent_tasks INTEGER NOT NULL,
    available_slots INTEGER NOT NULL,
    hardware TEXT,                   -- JSON
    status TEXT NOT NULL DEFAULT 'idle',
    last_heartbeat TEXT NOT NULL,
    registered_at TEXT NOT NULL
);
```

### 8. 配置扩展

```python
class VaultConfig(BaseSettings):
    # --- Orchestrator ---
    jobs_db_path: Path | None = None
    max_concurrent_jobs_global: int = 100
    max_jobs_per_user: int = 10
    worker_heartbeat_timeout_s: int = 60
    step_lease_timeout_s: int = 1200
    resource_profiles_order: list[str] = ["cpu-only", "gpu-medium", "gpu-large"]

    # --- External Cloud ---
    azure_asr_max_concurrent: int = 5
    azure_asr_circuit_breaker_threshold: int = 5
    azure_asr_circuit_breaker_cooldown_s: int = 60
```

## 与现有 API 的迁移关系

| 现有 API | 新 API | 说明 |
|----------|--------|------|
| `GET /ingest/tasks` | `GET /internal/steps/lease` | Worker 拉取步骤 |
| `POST /ingest/tasks/{id}/claim` | 内置于 `/internal/steps/lease` | 拉取即锁定 |
| `POST /ingest/tasks/{id}/heartbeat` | `POST /internal/workers/{id}/heartbeat` | Worker 级心跳 |
| `POST /ingest/tasks/{id}/complete` | `POST /internal/steps/{id}/complete` | 步骤完成 |
| `POST /ingest/tasks/{id}/fail` | `POST /internal/steps/{id}/fail` | 步骤失败 |
| 无 | `POST /api/jobs` | 客户端创建任务 |
| 无 | `GET /api/jobs/{id}` | 步骤级进度查询 |
| 无 | `POST /internal/workers/register` | Worker 注册 |

过渡期：旧 `/ingest/tasks` 系列 API 保留但标记 deprecated。

## 分阶段落地

| 阶段 | 内容 | 前置 |
|------|------|------|
| Phase 1a | 共享文件存储挂载到 Worker，去掉 Vault 文件 HTTP 中转 | Docker volume 配置 |
| Phase 1b | Orchestrator + DAG 引擎 + 步骤级状态机 + 重试 | 无 |
| Phase 2 | 存储抽象层切到 S3 兼容对象存储 | MinIO/S3 部署 |
| Phase 3 | SSE/WebSocket 推送 + 自动扩缩容 | 可选 |

## Capabilities

### New Capabilities
- `vault-orchestrator`: DAG 编排引擎、步骤状态机、并发控制、重试补偿
- `vault-job-api`: 客户端任务创建/查询/取消 API
- `vault-worker-api`: Worker 注册、心跳、步骤领取/回报 API
- `vault-storage-abstraction`: 统一 artifact URI 与存储抽象层

### Modified Capabilities
- `spec.local.vault.app_ingest`: 旧任务 API deprecated，转发到 orchestrator
- `spec.local.worker.inf_task-fetch`: Worker 适配新 Internal API + 直读直写存储

## Impact

**新增代码**（Vault 侧）:
- `vault/src/hemory_vault/orchestrator/` — 新子域
  - `models.py`: Job, JobStep, Artifact, Attempt, Worker 模型
  - `db.py`: jobs.db 初始化与 CRUD
  - `engine.py`: DAG 引擎 + 步骤调度 + 并发控制
  - `api.py`: `/api/jobs` + `/internal/workers` + `/internal/steps`
  - `profiles.py`: 资源档位与任务类型注册
  - `circuit_breaker.py`: 外部云熔断器
  - `storage.py`: StorageClient 抽象层

**修改代码**:
- `config.py`: 新增编排相关配置
- `ingest/api.py`: 旧 API deprecated

**Worker 侧**:
- 新增 `StorageClient` 直读直写
- 适配步骤级 API（lease/progress/complete/fail）

## Risks

1. **共享文件系统单点**：NFS/volume 故障影响所有 Worker。缓解：Phase 2 切 S3。
2. **DAG 复杂度**：步骤依赖管理增加复杂度。缓解：先支持线性 + fan-out/fan-in，不做通用 DAG。
3. **向后兼容**：旧 Worker 使用 `/ingest/tasks`。缓解：保留旧 API 转发层。
4. **SQLite 并发**：高并发写入瓶颈。缓解：WAL 模式 + 私有部署场景并发量低。

## 验收指标

1. Vault 出入网字节下降 70% 以上
2. 同等机器下任务吞吐提升 2-4 倍
3. 长任务成功率 ≥ 99%
4. 故障恢复时间（MTTR）控制在分钟级
