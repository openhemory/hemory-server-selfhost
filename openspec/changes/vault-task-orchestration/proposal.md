## Why

当前 Vault 同时承担 API 网关、任务调度、文件中转三重职责，导致：

1. **I/O 放大**：Worker 通过 Vault HTTP 拉/传大文件，所有音频数据经 Vault 中转，出入网带宽成为瓶颈。
2. **长任务不透明**：多步骤任务缺少统一状态机，客户端只能粗粒度轮询。
3. **外部云无保护**：外部 ASR 服务并发调用缺少限流、重试、熔断。
4. **失败恢复粗糙**：任务失败后整体重跑，无法只重跑失败片段。
5. **缺少智能分段**：录音没有自动按对话场景分段，用户需手动管理大量连续录音。

本 change 采用"控制面/数据面分离 + Artifact 引用传递 + DAG 编排 + 五步流水线 + 强容错"架构，分阶段落地。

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
│                                                       │
│  ┌───────────────────────────────────────────────────┐ │
│  │  Conversation API (existing)                       │ │
│  │  POST /ingest/transcription     ← 创建 conv       │ │
│  │  POST /internal/timeline/enhance ← 更新 timeline   │ │
│  └───────────────────────────────────────────────────┘ │
└──────────────────────────────────────────────────────┘
         │ lease step                    ▲ complete/fail
         ▼                               │
   ┌───────────┐                  ┌───────────┐
   │ Worker    │ ──fs://直读写──→ │  Storage   │
   │           │                  │ vault_data │
   │ 配置:     │                  │ fs:// now  │
   │ vault_data│                  │ s3:// next │
   │ =挂载路径 │                  └───────────┘
   └───────────┘
         │
         ├──→ OpenRouter LLM  ← 对话分段 + 标题摘要
         └──→ ASR Service     ← 专业转写 + 说话人分离
```

**关键变化**：
- Worker 通过配置 `vault_data_path` 直读直写 Vault 数据目录，Vault 只传元数据和 artifact_uri
- 处理产物中，SRT 等文件直接写入 `fs://vault_data`；conversation 创建等重要操作通过 Vault API 写入

## What Changes

### 1. 任务模型（Job → Step → Artifact）

从扁平 task 升级为分层模型：

| 概念 | 说明 |
|------|------|
| `job` | 用户视角任务（如"处理这段音频"） |
| `job_step` | DAG 节点，可 fan-out/fan-in |
| `artifact` | 每步产物引用（`fs://...` 或 `s3://...`），步骤间仅传 URI |
| `attempt` | 步骤的重试记录 |

状态机：
```
Job:      PENDING → RUNNING → SUCCEEDED / FAILED / CANCELED
Step:     QUEUED → LEASED → RUNNING → SUCCEEDED / FAILED
Attempt:  RUNNING → SUCCEEDED / FAILED
```

### 2. 五步流水线（核心处理流程）

```
job: process audio recording
  │
  ├─ Step 1: 预处理 ASR（preprocess_asr）
  │    ─ 读取 fs://vault_data/{user}/audio/.../ 下的原始音频
  │    ─ FFmpeg 转码 → VAD 分段 → 预处理 ASR 转写
  │    ─ 产出：带精确时间戳的 SRT 字幕文件
  │    ─ 输出直接写入 fs://vault_data（同目录下 .srt 文件）
  │
  ├─ Step 2: 对话分段（conversation_segmentation）
  │    ─ 输入：Step 1 的 SRT（时间线 ASR）+ 对应录音的元数据
  │    ─ 调用 OpenRouter 廉价大模型（如 gemini-2.0-flash）
  │    ─ 使用分段 prompt：将时间线上的 ASR 文本按对话场景分段
  │    ─ 每个分段输出：开始时间、结束时间、简要标题、摘要
  │    ─ 通过 Vault API（POST /ingest/transcription）创建 conversation
  │    ─ conversation 填入开始时间、结束时间、标题、摘要
  │
  ├─ Step 3: 专业 ASR 转写（professional_asr）  [fan-out]
  │    ─ 触发条件：用户交互 star 某个 conversation，或根据策略自动选择
  │    ─ 根据 conversation 的时间范围，从 audio 时间线中动态提取多段音频
  │    ─ fan-out 并行发送给 ASR 服务转写
  │    ─ 每段 ASR 结果包含说话人区分（spk_01, spk_02...）
  │    ─ 合并时按不同分段重命名说话人：p1_spk_01, p1_spk_02, p2_spk_01...
  │    ─ fan-in 合并生成 conversation 正式 ASR
  │    ─ 产出通过 Vault API 更新 conversation 的 SRT
  │
  ├─ Step 4: 声纹聚类（voiceprint_clustering）
  │    ─ 输入：Step 3 的 ASR（含 pN_spk_N 标记）+ 对应的音频特征片段
  │    ─ 从特征片段音频计算声纹向量
  │    ─ 对所有 pN_spk_N 进行跨分段声纹聚类
  │    ─ 合并同一说话人的不同标签（如 p1_spk_01 = p3_spk_02）
  │    ─ 产出：统一说话人标签的 ASR + 声纹向量
  │
  └─ Step 5: 声纹匹配（voiceprint_matching）
       ─ 输入：Step 4 的声纹向量 + 聚类结果
       ─ 与用户声纹库进行匹配
       ─ 匹配成功：将说话人标签替换为已知姓名
       ─ 匹配失败：添加新的说话人到声纹库
       ─ 产出通过 Vault API 更新 conversation 的说话人信息
```

**失败恢复**：
- Step 3 fan-out 中某段失败 → 只重跑失败片段，已成功分段的产物保留
- Step 1/2 失败 → 整步重试，不影响其他 job
- Step 4/5 失败 → 重试，不影响已生成的 ASR

### 3. Client-Facing API（JWT 认证）

```python
# 创建任务
POST /api/jobs
Authorization: Bearer <jwt>
Body: {
    "type": "audio_processing",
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
    "type": "audio_processing",
    "status": "running",
    "progress": 0.35,
    "current_step": "conversation_segmentation",
    "steps": [
        {"name": "preprocess_asr", "status": "succeeded"},
        {"name": "conversation_segmentation", "status": "running", "progress": "2/5"},
        {"name": "professional_asr", "status": "queued"},
        {"name": "voiceprint_clustering", "status": "queued"},
        {"name": "voiceprint_matching", "status": "queued"}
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
    "capabilities": ["preprocess_asr", "conversation_segmentation",
                     "professional_asr", "voiceprint_clustering",
                     "voiceprint_matching"],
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
GET /internal/steps/lease?worker_id=xxx&capabilities=preprocess_asr,conversation_segmentation
→ 200 {
    "step_id": "...",
    "job_id": "...",
    "type": "preprocess_asr",
    "params": {"base_name": "20260226_140000", "user_id": "user123"},
    "input_artifacts": [
        {"name": "audio_raw", "uri": "fs://vault_data/user123/audio/2026/0226/20260226_140000.aac"}
    ]
}
→ 204 No Content

# 上报进度
POST /internal/steps/{step_id}/progress
Body: {"worker_id": "...", "progress": 0.65, "message": "transcribing segment 3/5..."}

# 步骤完成
POST /internal/steps/{step_id}/complete
Body: {
    "worker_id": "...",
    "output_artifacts": [
        {"name": "preprocess_srt", "uri": "fs://vault_data/user123/audio/2026/0226/20260226_140000.srt"}
    ]
}

# 步骤失败
POST /internal/steps/{step_id}/fail
Body: {"worker_id": "...", "error": "ASR service 429", "retryable": true}
```

### 5. Worker 存储配置与读写策略

Worker 通过配置文件直接访问 Vault 数据目录：

```python
class WorkerConfig(BaseSettings):
    # Vault 数据目录挂载路径（fs:// URI 的根路径）
    vault_data_path: Path = Path("/vault_data")
    # ...其他配置
```

**读写策略**：

| 操作 | 方式 | 说明 |
|------|------|------|
| 读取原始音频 | `fs://` 直读 | Worker 直接从 vault_data 目录读取 |
| 写入预处理 SRT | `fs://` 直写 | 直接写入 vault_data 对应的音频目录 |
| 创建 conversation | Vault API | 通过 `POST /ingest/transcription` 调用 |
| 更新 conversation ASR | Vault API | 通过 Vault API 写入正式转写结果 |
| 更新说话人信息 | Vault API | 通过 Vault API 更新声纹匹配结果 |
| 读取录音元数据 | `fs://` 直读 | Worker 直接读取元数据 JSON |
| 写入 VAD segments | `fs://` 直写 | 中间产物直接写入 |

**原则**：数据文件（SRT、VAD segments 等）直接读写 fs://；涉及业务逻辑和数据一致性的操作（conversation 创建、ASR 更新、声纹库更新）通过 Vault API。

部署配置（Docker volume 挂载）：
```yaml
services:
  worker:
    volumes:
      - vault_data:/vault_data:rw  # 与 Vault 共享同一 volume
    environment:
      HEMORY_WORKER_VAULT_DATA_PATH: /vault_data
```

### 6. Artifact URI 与存储抽象

统一 URI 规范，Worker 通过 `vault_data_path` 直读直写：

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

### 7. 外部服务保护

对 OpenRouter LLM 和 ASR 服务：
- 令牌桶限流（per-provider 并发上限）
- 熔断器（连续失败 N 次后暂停调用，冷却后半开探测）
- 指数退避重试（429/5xx 自动重试）
- 慢任务隔离队列与超时切断

### 8. 持久化（SQLite jobs.db）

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

### 9. 配置扩展

```python
class VaultConfig(BaseSettings):
    # --- Orchestrator ---
    jobs_db_path: Path | None = None
    max_concurrent_jobs_global: int = 100
    max_jobs_per_user: int = 10
    worker_heartbeat_timeout_s: int = 60
    step_lease_timeout_s: int = 1200
    resource_profiles_order: list[str] = ["cpu-only", "gpu-medium", "gpu-large"]

    # --- External Service Protection ---
    asr_max_concurrent: int = 5
    asr_circuit_breaker_threshold: int = 5
    asr_circuit_breaker_cooldown_s: int = 60
    llm_max_concurrent: int = 10
    llm_circuit_breaker_threshold: int = 5
    llm_circuit_breaker_cooldown_s: int = 30

class WorkerConfig(BaseSettings):
    # --- Storage ---
    vault_data_path: Path = Path("/vault_data")   # fs:// 根路径，挂载 Vault 数据目录

    # --- LLM (对话分段) ---
    llm_provider: str = "openrouter"
    llm_api_key: str = ""
    llm_model: str = "google/gemini-2.0-flash-001"  # 廉价模型用于分段
    llm_base_url: str = "https://openrouter.ai/api/v1"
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
| `POST /ingest/transcription` | 保留 | Worker 创建 conversation 时调用 |

过渡期：旧 `/ingest/tasks` 系列 API 保留但标记 deprecated。

## 分阶段落地

| 阶段 | 内容 | 前置 |
|------|------|------|
| Phase 1a | Worker `vault_data_path` 配置，共享文件存储挂载，去掉 Vault 文件 HTTP 中转 | Docker volume 配置 |
| Phase 1b | Orchestrator + DAG 引擎 + 五步流水线状态机 + 重试 | 无 |
| Phase 1c | Step 1（预处理 ASR）+ Step 2（对话分段）实现 | worker-preprocess change |
| Phase 1d | Step 3（专业 ASR）+ Step 4/5（声纹聚类与匹配）实现 | Phase 1c |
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
- `spec.local.worker.dom_preprocess`: Worker 适配新 Internal API + 直读直写存储（预处理 ASR 本身由 worker-preprocess change 实现）

## Impact

**新增代码**（Vault 侧）:
- `vault/src/hemory_vault/orchestrator/` — 新子域
  - `models.py`: Job, JobStep, Artifact, Attempt, Worker 模型
  - `db.py`: jobs.db 初始化与 CRUD
  - `engine.py`: DAG 引擎 + 步骤调度 + 并发控制
  - `api.py`: `/api/jobs` + `/internal/workers` + `/internal/steps`
  - `profiles.py`: 资源档位与任务类型注册（五步流水线 DAG 模板）
  - `circuit_breaker.py`: 外部服务熔断器
  - `storage.py`: StorageClient 抽象层

**修改代码**:
- `config.py`: 新增编排相关配置
- `ingest/api.py`: 旧 API deprecated

**Worker 侧**:
- `config.py`: 新增 `vault_data_path`（fs:// 根路径）、LLM 配置
- 新增 `StorageClient` 直读直写
- 新增对话分段模块（LLM 调用 + conversation 创建）
- 适配步骤级 API（lease/progress/complete/fail）
- 专业 ASR 模块（fan-out 并行 + 说话人分段重命名 + fan-in 合并）
- 声纹聚类与匹配模块

## Risks

1. **共享文件系统单点**：NFS/volume 故障影响所有 Worker。缓解：Phase 2 切 S3。
2. **DAG 复杂度**：五步流水线 + fan-out/fan-in 增加复杂度。缓解：先支持线性 + fan-out/fan-in，不做通用 DAG。
3. **LLM 分段质量**：廉价模型分段可能不准确。缓解：分段 prompt 迭代优化 + 用户可手动调整。
4. **说话人重命名一致性**：跨分段 pN_spk_N 合并依赖声纹聚类准确率。缓解：Step 4/5 可独立重跑。
5. **向后兼容**：旧 Worker 使用 `/ingest/tasks`。缓解：保留旧 API 转发层。
6. **SQLite 并发**：高并发写入瓶颈。缓解：WAL 模式 + 私有部署场景并发量低。

## 验收指标

1. Vault 出入网字节下降 70% 以上
2. 同等机器下任务吞吐提升 2-4 倍
3. 录音自动分段为有意义的 conversation，每个含标题和摘要
4. 专业 ASR 转写准确率达到商用水平，说话人区分正确
5. 声纹匹配覆盖率 ≥ 90%（已知说话人）
6. 故障恢复时间（MTTR）控制在分钟级
