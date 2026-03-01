# Design: Vault 长任务编排与高 I/O 优化

## 关键技术决策

### 决策 1：控制面/数据面分离

**选择**：Vault 只处理元数据与任务控制（控制面），Worker 直读直写存储（数据面）。

**理由**：
- 当前所有音频文件经 Vault HTTP 中转，I/O 放大严重
- 分离后 Vault 出入网字节可下降 70%+
- Worker 直读共享存储延迟更低，吞吐更高

**实现**：
- Phase 1：Docker volume 将 vault_data 挂载到 Worker 容器，Worker 通过 `fs://` URI 直接访问
- Phase 2：切换到 S3 兼容对象存储，Worker 通过 `s3://` URI 访问
- Vault API 响应中只包含 artifact URI，不包含文件内容

### 决策 2：Job → Step → Artifact 分层模型

**选择**：从扁平 task 升级为 job/step/artifact/attempt 四层模型。

**理由**：
- 音频转写是多步骤流程（VAD → 分段 ASR → 合并 → 声纹），扁平 task 无法表达依赖关系
- fan-out/fan-in 模式需要分片级独立调度和重试
- 客户端需要步骤级进度可见性

**数据模型**：
```
job (用户视角)
  └─ job_step (DAG 节点，可 fan-out)
       ├─ artifact (产物引用，URI)
       └─ attempt (重试记录)
```

### 决策 3：DAG 引擎 — 线性 + fan-out/fan-in

**选择**：支持线性依赖和 fan-out/fan-in，不做通用 DAG。

**理由**：
- 当前所有任务流程都是线性 + 并发分段模式
- 通用 DAG 引擎复杂度高，收益低
- 保持简单，后续需要时再扩展

**实现**：
- 每个 job type 注册一个 DAG 模板（步骤列表 + 依赖关系）
- fan-out 步骤在前置步骤完成后动态展开（根据 segments manifest 确定分片数）
- fan-in 步骤等待所有分片完成后就绪
- 步骤就绪判定：所有 depends_on 步骤均为 succeeded

### 决策 4：SQLite WAL + jobs.db

**选择**：继续使用 SQLite WAL 模式，数据库从 tasks.db 升级为 jobs.db。

**理由**：
- 私有部署场景并发量低（< 10 Worker），SQLite 足够
- WAL 模式支持并发读写，不阻塞 Worker 拉取
- 无需引入 PostgreSQL 等外部依赖

**表结构**：jobs、job_steps、artifacts、attempts、workers 五张表。
- job_steps 增加 depends_on（JSON 数组）、shard_index、shard_total 字段支持 DAG
- artifacts 表记录每步产物的 URI 和 content_hash

### 决策 5：Pull 模式 + 租约超时

**选择**：Worker 主动拉取步骤（Pull），拉取即获得租约，超时自动回收。

**理由**：
- Pull 模式让 Worker 自主控制节奏，避免过载
- 租约超时（step_lease_timeout_s）防止步骤悬挂
- 与现有 Worker 拉取模式一致，迁移成本低

**实现**：
- `GET /internal/steps/lease` 原子分配：SELECT + UPDATE 在同一事务
- 分配优先级：priority ASC → created_at ASC → resource_profile 匹配
- 租约超时后 Orchestrator 自动重置为 queued

### 决策 6：外部云保护 — 令牌桶 + 熔断

**选择**：对 Azure ASR 等外部服务实施令牌桶限流 + 熔断器。

**理由**：
- Azure ASR 有并发限制，无保护会触发 429
- 连续失败时继续调用浪费资源且延长恢复时间
- 需要在 Orchestrator 层面控制，而非 Worker 各自为政

**实现**：
- Orchestrator 维护 per-provider 的 leased 步骤计数，达到上限时不再分配
- 熔断器状态：CLOSED → OPEN（连续 N 次失败）→ HALF_OPEN（冷却后探测）→ CLOSED
- Worker 侧实施指数退避重试（1s, 2s, 4s...，上限 60s）

### 决策 7：Artifact URI 规范与 StorageClient

**选择**：统一 `fs://` / `s3://` URI 规范，Worker 通过 StorageClient 抽象层访问。

**理由**：
- 步骤间只传 URI 不传文件，消除 Vault 中转
- URI scheme 抽象使 Phase 1（共享 FS）到 Phase 2（S3）平滑切换
- Worker 本地缓存按 content_hash 去重，减少重复读取

**实现**：
```python
class StorageClient:
    def read(self, uri: str) -> bytes: ...
    def write(self, uri: str, data: bytes) -> str: ...
    def exists(self, uri: str) -> bool: ...
```
- `fs://` 后端：直接 Path 操作
- `s3://` 后端：boto3 / httpx（Phase 2）
- 本地缓存：`~/.hemory_cache/` 按 content_hash 存储，TTL + 大小上限

### 决策 8：分阶段落地策略

**选择**：三阶段渐进式落地，每阶段独立可交付。

| 阶段 | 内容 | 验收 |
|------|------|------|
| Phase 1a | 共享文件存储挂载 Worker，Vault 不再中转文件 | Vault 出入网下降 70%+ |
| Phase 1b | Orchestrator + DAG + 步骤级状态机 + 重试 | 长任务成功率 ≥ 99% |
| Phase 2 | StorageClient 切 S3 兼容对象存储 | 去除共享 FS 依赖 |
| Phase 3 | SSE/WebSocket 推送 + 自动扩缩容 | 实时进度推送 |

**回滚策略**：
- 每阶段保留旧路径开关（`use_legacy_file_transfer=true`）
- 灰度切流：先 10% 任务走新路径，观察后全量
- 数据格式不变，回滚不影响已有数据

### 决策 9：旧 API 兼容层

**选择**：旧 `/ingest/tasks` 系列 API 保留但标记 deprecated，内部转发到 Orchestrator。

**理由**：
- 旧 Worker 仍使用 `/ingest/tasks` API，需要过渡期
- 新旧 API 并行运行，逐步迁移

**实现**：
- 所有旧端点添加 `Deprecation: true` 响应头
- 旧端点内部映射到 Orchestrator 对应操作
- 旧 Worker 迁移完成后移除兼容层

## 模块结构

```
vault/src/hemory_vault/orchestrator/
├── __init__.py
├── models.py          # Job, JobStep, Artifact, Attempt, Worker 模型
├── db.py              # jobs.db 初始化、迁移、CRUD
├── engine.py          # DAG 引擎：步骤就绪判定、fan-out 展开、fan-in 收集
├── scheduler.py       # 步骤调度：资源匹配、优先级排序、租约管理
├── api.py             # /api/jobs + /internal/workers + /internal/steps
├── profiles.py        # 资源档位与步骤类型注册
├── circuit_breaker.py # 外部云熔断器
└── storage.py         # StorageClient 抽象层（fs:// + s3://）
```

## 与其他 Change 的关系

- `worker-task-processing`：需要适配新的步骤级 API（lease/complete/fail）和 StorageClient
- `worker-transcription`：ASR 步骤将作为 fan-out 分片执行，需适配分段输入
- `worker-ops`：Worker 部署需挂载共享存储 volume
- 其他 change 无直接冲突
