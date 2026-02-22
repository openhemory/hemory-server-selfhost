## Context

当前 Hemory 系统中，音频处理流程分散在多个服务中：
- **Watch App** 上传原始音频到 Vault 的 `{user_id}/audio/{YYYY}/{MMDD}/` 目录
- **Vault** 接收音频后，仅存储文件和元数据（JSON），不执行转写和声纹识别
- **Router** 曾承担部分转写任务，但与 Vault 职责重叠，架构不清晰

现有问题：
1. **缺少专职处理服务**：音频转写、声纹识别等计算密集型任务无独立服务承载
2. **无法水平扩展**：单一服务无法应对多用户并发处理需求
3. **任务分配缺失**：多个处理实例会重复处理同一任务，缺乏互斥机制
4. **断点恢复困难**：处理失败后无法从中间步骤恢复，需重新开始

本设计引入 **Worker 服务**，作为独立的音频处理引擎，从 Vault 拉取任务、执行处理流水线、回传结果，支持分布式部署和任务互斥。

## Goals / Non-Goals

**Goals:**
- 构建独立的 Worker 服务，支持分布式部署（多实例并行处理）
- 实现任务拉取机制：Worker 从 Vault 的 audio 目录扫描待处理任务
- 实现任务锁定机制：Vault 提供 API 确保多个 Worker 之间任务互斥
- 实现完整处理流水线：预处理（FFmpeg）→ 转写（Whisper）→ 声纹识别（WeSpeaker）→ 结果回传
- 支持任务优先级、失败重试、断点恢复
- 提供健康检查和指标监控端点

**Non-Goals:**
- 不改变 Watch App 的上传流程（仍上传到 Vault audio 目录）
- 不在 Worker 中实现摘要生成（由 Vault 的后处理链负责）
- 不支持实时流式转写（仍为批处理模式）
- 不在本阶段实现 Celery 等外部队列（使用内置队列）

## Decisions

### Decision 1: Worker 从 Vault 拉取任务（Pull 模式）vs Vault 推送任务（Push 模式）

**选择：Pull 模式**

**理由：**
- **简化 Vault 逻辑**：Vault 无需维护 Worker 注册表、健康检查、负载均衡
- **Worker 自主控制**：Worker 根据自身资源（CPU/GPU/内存）决定是否接收新任务
- **容错性更好**：Worker 崩溃后，任务锁自动超时释放，其他 Worker 可接管
- **部署灵活**：新增 Worker 实例无需通知 Vault，直接启动即可

**替代方案（Push 模式）：**
- Vault 维护 Worker 注册表，主动推送任务到空闲 Worker
- 优点：任务分配更精确，可实现复杂调度策略
- 缺点：Vault 职责过重，Worker 崩溃需要心跳检测和任务重分配

### Decision 2: 任务锁定机制 — 文件锁 vs 数据库锁 vs Redis 锁

**选择：Vault 侧基于文件的状态标记 + 超时机制**

**理由：**
- **与现有架构一致**：Vault 遵循 "filesystem as source of truth" 原则
- **无额外依赖**：不引入 Redis 或其他分布式锁服务
- **实现简单**：在 audio metadata JSON 中增加 `processing_status` 和 `worker_id` 字段
- **超时自动释放**：Worker 定期心跳更新 `last_heartbeat`，超时后其他 Worker 可接管

**实现细节：**
```json
{
  "schemaVersion": 1,
  "sessionId": "20250220_140000",
  "sessionStartTime": "2025-02-20T14:00:00Z",
  "segments": [...],
  "processing": {
    "status": "pending | processing | completed | failed",
    "worker_id": "worker-abc123",
    "claimed_at": "2025-02-20T14:01:00Z",
    "last_heartbeat": "2025-02-20T14:05:00Z",
    "completed_at": null,
    "error": null
  }
}
```

**替代方案（Redis 锁）：**
- 使用 Redis SETNX 实现分布式锁
- 优点：性能更高，锁管理更成熟
- 缺点：引入新依赖，增加部署复杂度，与 Vault 的 filesystem-first 原则冲突

### Decision 3: Worker 处理流水线架构 — 单进程串行 vs 多进程并行

**选择：单进程串行处理，支持多任务并发**

**理由：**
- **模型加载开销大**：Whisper 和 WeSpeaker 模型需预加载到内存/显存，多进程会重复加载
- **GPU 资源独占**：单 GPU 无法被多进程高效共享，串行处理更稳定
- **流水线步骤依赖**：预处理 → 转写 → 声纹识别有严格顺序，并行收益有限
- **并发通过多实例实现**：部署多个 Worker 实例（每个独占 GPU）实现并行

**架构：**
```
Worker 实例
├── Task Fetcher（定期扫描 Vault 任务列表）
├── Task Queue（内存队列，FIFO + 优先级）
├── Processing Pipeline（单线程执行）
│   ├── Preprocess（FFmpeg 转码、降噪、VAD）
│   ├── Transcribe（Whisper 推理）
│   ├── Voiceprint（WeSpeaker 推理）
│   └── Result Submit（POST /ingest/transcription）
└── Heartbeat Updater（定期更新任务心跳）
```

**替代方案（多进程并行）：**
- 使用 multiprocessing 或 Celery 实现流水线各阶段并行
- 优点：理论上可提升吞吐量
- 缺点：模型重复加载、GPU 竞争、进程间通信开销、实现复杂度高

### Decision 4: Vault 任务分配 API 设计 — RESTful vs 轮询扫描

**选择：RESTful API（GET /ingest/tasks + POST /ingest/tasks/{task_id}/claim）**

**理由：**
- **清晰的职责边界**：Vault 提供任务列表和锁定接口，Worker 负责调度
- **支持过滤和排序**：API 可返回按优先级、用户、时间排序的任务列表
- **便于监控和调试**：可通过 API 查询任务状态、Worker 分配情况
- **扩展性好**：未来可增加任务取消、优先级调整等功能

**API 设计：**
```
GET /ingest/tasks?status=pending&limit=10
→ 返回待处理任务列表（按优先级排序）

POST /ingest/tasks/{task_id}/claim
Body: {"worker_id": "worker-abc123"}
→ 声明任务锁定，返回任务详情（audio 路径、元数据）

POST /ingest/tasks/{task_id}/heartbeat
Body: {"worker_id": "worker-abc123"}
→ 更新心跳时间戳，防止超时释放

POST /ingest/tasks/{task_id}/complete
Body: {"worker_id": "worker-abc123", "result": {...}}
→ 标记任务完成（内部调用 /ingest/transcription）

POST /ingest/tasks/{task_id}/fail
Body: {"worker_id": "worker-abc123", "error": "..."}
→ 标记任务失败，记录错误信息
```

**替代方案（轮询扫描）：**
- Worker 直接扫描 Vault 的 audio 目录，通过文件锁竞争任务
- 优点：无需 API，实现简单
- 缺点：无法实现优先级、过滤、监控，文件锁竞争效率低

### Decision 5: Worker 失败重试策略 — 立即重试 vs 指数退避 vs 人工介入

**选择：指数退避 + 最大重试次数（3 次）**

**理由：**
- **避免雪崩**：立即重试可能因同一错误（如模型加载失败）导致资源耗尽
- **自动恢复**：临时错误（网络抖动、Vault 重启）可通过延迟重试自动恢复
- **人工介入门槛**：3 次失败后标记为 `failed`，需人工排查（如音频损坏、格式不支持）

**重试策略：**
- 第 1 次失败：等待 30 秒后重试
- 第 2 次失败：等待 2 分钟后重试
- 第 3 次失败：等待 5 分钟后重试
- 第 4 次失败：标记为 `failed`，停止重试，记录错误日志

**替代方案（立即重试）：**
- 失败后立即重新加入队列
- 优点：恢复速度快
- 缺点：可能因持续性错误导致 CPU/GPU 空转

### Decision 6: Worker 与 Vault 的认证方式 — JWT vs 共享密钥

**选择：共享密钥（X-Ingest-Secret）**

**理由：**
- **Worker 是受信基础设施**：不代表用户操作，无需 JWT 的用户身份验证
- **简化部署**：Worker 无需从 Router 获取 JWT，直接配置密钥即可
- **与现有 Vault 认证兼容**：Vault 已支持 `X-Ingest-Secret` 认证（用于 Worker 调用 /ingest/transcription）

**配置：**
```bash
# Worker 配置
HEMORY_WORKER_VAULT_URL=https://vault.hemory.net
HEMORY_WORKER_VAULT_SECRET=shared-secret-123

# Vault 配置
HEMORY_VAULT_INGEST_SECRET=shared-secret-123
```

**替代方案（JWT）：**
- Worker 使用服务账号 JWT 调用 Vault
- 优点：更细粒度的权限控制
- 缺点：增加 Router 依赖，部署复杂度高

## Risks / Trade-offs

### Risk 1: 任务锁超时导致重复处理
**场景**：Worker A 处理任务时网络中断，心跳超时，Worker B 接管任务并完成。Worker A 恢复后继续处理并提交结果。

**缓解措施**：
- Vault 的 `/ingest/transcription` 接口支持幂等性（检查 conv_id 是否已存在）
- Worker 提交结果前检查任务状态，若已被其他 Worker 完成则放弃提交
- 心跳超时时间设置为处理时间的 2 倍（如 10 分钟音频，超时 20 分钟）

### Risk 2: Worker 崩溃导致任务永久锁定
**场景**：Worker 在处理任务时崩溃，未释放锁，任务永久处于 `processing` 状态。

**缓解措施**：
- 基于 `last_heartbeat` 的超时机制：超过阈值后，其他 Worker 可强制接管
- Vault 提供管理接口 `POST /ingest/tasks/{task_id}/unlock`，允许手动释放锁

### Risk 3: 长音频处理导致内存溢出
**场景**：处理 2 小时音频时，Whisper 模型推理占用大量内存，导致 OOM。

**缓解措施**：
- 长音频分片处理：超过 30 分钟的音频按 10 分钟切割，分别转写后合并 SRT
- 内存监控：Worker 启动时检查可用内存，不足时拒绝接收新任务
- 配置最大音频时长限制（如 3 小时），超过则标记为失败

### Risk 4: GPU 资源竞争
**场景**：多个 Worker 实例部署在同一台机器，竞争单个 GPU，导致推理速度下降。

**缓解措施**：
- 推荐部署模式：每个 GPU 对应一个 Worker 实例
- 使用 `CUDA_VISIBLE_DEVICES` 环境变量隔离 GPU
- 提供 CPU-only 模式（性能较低，适用于低负载场景）

### Risk 5: Vault audio 目录扫描性能问题
**场景**：用户数量增长后，Worker 扫描 `{user_id}/audio/` 目录耗时过长。

**缓解措施**：
- 使用 Vault 的 `/ingest/tasks` API 代替直接扫描文件系统
- Vault 维护待处理任务的内存索引（基于 audio metadata JSON 的 `processing.status`）
- 限制单次返回任务数量（如 10 个），Worker 处理完后再请求

## Migration Plan

### Phase 1: Worker 服务基础框架（Week 1）
1. 创建 `worker/` 目录，初始化 Python 项目（pyproject.toml, src layout）
2. 实现 Worker 配置管理（pydantic-settings）
3. 实现任务拉取逻辑（调用 Vault `/ingest/tasks` API）
4. 实现任务队列（内存 FIFO 队列）
5. 实现健康检查端点（GET /health）

### Phase 2: Vault 任务分配 API（Week 1-2）
1. 扩展 Vault audio metadata JSON 格式（增加 `processing` 字段）
2. 实现 `GET /ingest/tasks` 端点（扫描 audio 目录，返回待处理任务）
3. 实现 `POST /ingest/tasks/{task_id}/claim` 端点（任务锁定）
4. 实现 `POST /ingest/tasks/{task_id}/heartbeat` 端点（心跳更新）
5. 实现超时释放逻辑（后台任务定期检查 `last_heartbeat`）

### Phase 3: Worker 处理流水线（Week 2-3）
1. 实现预处理模块（FFmpeg 转码、降噪、VAD 切割）
2. 实现转写模块（Whisper 推理、SRT 生成）
3. 实现声纹识别模块（WeSpeaker 推理、说话人分离）
4. 实现结果提交模块（调用 Vault `/ingest/transcription`）
5. 实现断点恢复（保存中间结果到临时目录）

### Phase 4: 并发控制和重试（Week 3-4）
1. 实现任务优先级队列（基于用户、时间、音频时长）
2. 实现失败重试（指数退避 + 最大重试次数）
3. 实现心跳更新（后台线程定期调用 `/heartbeat`）
4. 实现内存监控（超过阈值时暂停接收新任务）

### Phase 5: 测试和部署（Week 4）
1. 单元测试（各模块独立测试）
2. 集成测试（Worker + Vault 端到端测试）
3. 性能测试（长音频、并发任务、GPU 利用率）
4. 部署文档（Docker 镜像、启动脚本、配置示例）

### Rollback Strategy
- Worker 服务独立部署，不影响现有 Vault 和 Router
- 若 Worker 出现问题，可停止所有 Worker 实例，任务锁自动超时释放
- Vault 的 `/ingest/tasks` API 向后兼容，不影响现有 `/ingest/audio` 和 `/ingest/transcription` 接口

## Open Questions

1. **任务优先级策略**：按用户付费等级、音频时长、上传时间排序？需产品团队确认。
2. **Worker 实例数量规划**：单用户场景（Mac mini）vs 多用户 SaaS 场景（云端）的部署差异？
3. **模型版本管理**：Whisper 和 WeSpeaker 模型如何更新？是否需要版本控制和 A/B 测试？
4. **监控指标**：需要上报哪些指标（任务吞吐量、平均处理时间、GPU 利用率）？使用 Prometheus 还是自定义？
5. **成本优化**：云端部署时，是否需要支持 Spot 实例（可能被中断）？如何处理中断时的任务恢复？
