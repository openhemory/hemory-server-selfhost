# Design: Vault 任务编排与五步音频处理流水线

## 关键技术决策

### 决策 1：控制面/数据面分离

**选择**：Vault 只处理元数据与任务控制（控制面），Worker 直读直写存储（数据面）。

**理由**：
- 当前所有音频文件经 Vault HTTP 中转，I/O 放大严重
- 分离后 Vault 出入网字节可下降 70%+
- Worker 直读共享存储延迟更低，吞吐更高

**实现**：
- Phase 1：Docker volume 将 vault_data 挂载到 Worker 容器，Worker 通过 `vault_data_path` 配置直接访问
- Phase 2：切换到 S3 兼容对象存储，Worker 通过 `s3://` URI 访问
- Vault API 响应中只包含 artifact URI，不包含文件内容

### 决策 2：Job → Step → Artifact 分层模型

**选择**：从扁平 task 升级为 job/step/artifact/attempt 四层模型。

**理由**：
- 五步流水线（预处理 ASR → 对话分段 → 专业 ASR → 声纹聚类 → 声纹匹配）需要表达步骤依赖和 fan-out/fan-in
- 客户端需要步骤级进度可见性
- 分片级独立调度和重试要求细粒度模型

**数据模型**：
```
job (用户视角)
  └─ job_step (DAG 节点，可 fan-out)
       ├─ artifact (产物引用，URI)
       └─ attempt (重试记录)
```

### 决策 3：五步流水线 DAG 模板

**选择**：注册 `audio_processing` job type 对应的五步 DAG 模板。

**理由**：
- 音频处理流程明确：预处理 → 分段 → 专业转写 → 聚类 → 匹配
- Step 3（专业 ASR）需要 fan-out/fan-in 支持并行分段转写
- Step 3 可由用户手动触发（star）或策略自动触发，需要支持条件性执行

**DAG 依赖关系**：
```
Step 1: preprocess_asr         (无前置)
Step 2: conversation_segmentation  (depends_on: Step 1)
Step 3: professional_asr       (depends_on: Step 2, fan-out/fan-in, 条件触发)
Step 4: voiceprint_clustering  (depends_on: Step 3)
Step 5: voiceprint_matching    (depends_on: Step 4)
```

**条件触发机制**：
- Step 1→2 为自动连续执行，音频上传后即开始
- Step 3 默认为 `queued_conditional` 状态，需要外部触发（用户 star 或策略选择）才变为 `queued`
- 触发 API：`POST /api/jobs/{job_id}/trigger-step?step=professional_asr`
- 策略自动触发：Orchestrator 可配置自动规则（如 conversation duration > 阈值）

### 决策 4：Worker 读写策略——fs:// 直读写 + Vault API 写入

**选择**：数据文件通过 fs:// 直读写，业务操作通过 Vault API。

**理由**：
- SRT、VAD segments 等中间产物无需事务保证，直写性能最高
- Conversation 创建涉及索引更新、timeline 维护等业务逻辑，必须走 Vault API 保证一致性
- 声纹库更新同理，需要 Vault 侧的锁和验证

**分类规则**：

| 类别 | 方式 | 示例 |
|------|------|------|
| 读取源数据 | fs:// 直读 | 原始音频、录音元数据 JSON |
| 写入中间产物 | fs:// 直写 | 预处理 SRT、VAD segments JSON |
| 创建业务实体 | Vault API | conversation 创建（POST /ingest/transcription） |
| 更新业务实体 | Vault API | conversation ASR 更新、说话人信息更新 |
| 更新声纹库 | Vault API | 声纹向量存储、说话人匹配结果 |

### 决策 5：对话分段——LLM 驱动 + 分段 Prompt

**选择**：使用 OpenRouter 廉价大模型（如 gemini-2.0-flash）进行对话分段。

**理由**：
- 对话分段是语义理解任务，规则引擎难以覆盖多样的场景切换
- 廉价模型（Flash 级别）成本极低，速度快，分段任务不需要高端模型
- Prompt 可迭代优化，无需改代码

**实现**：
- 输入：Step 1 的 SRT 文本（时间线 ASR）+ 录音元数据（录音时间、时长等）
- 分段 Prompt 策略：
  - 将连续时间段的 ASR 文本合并后发送给 LLM
  - LLM 识别对话场景的切换点（话题变化、环境变化、长静音等）
  - 输出结构化 JSON：每个分段包含 `start_time`、`end_time`、`title`、`summary`
- 对话过长时分批处理：按时间窗口（如 30 分钟）分批提交，保留上下文重叠
- 调用 Vault API `POST /ingest/transcription` 创建每个 conversation

**LLM 调用配置**：
```python
# Worker 配置
llm_provider: str = "openrouter"
llm_api_key: str = ""
llm_model: str = "google/gemini-2.0-flash-001"
llm_base_url: str = "https://openrouter.ai/api/v1"
```

### 决策 6：专业 ASR fan-out 与说话人重命名

**选择**：按 conversation 时间范围动态提取音频段，fan-out 并行转写，合并时按分段重命名说话人。

**理由**：
- 每个 conversation 的时间范围可能跨越多个原始录音段
- 并行转写提升吞吐，每段独立可重试
- 不同分段的 spk_N 标签无全局一致性，需要加前缀区分

**实现**：

1. **音频提取**：根据 conversation 的 `start_time`/`end_time`，从 audio 时间线定位对应的原始录音文件，使用 FFmpeg 按时间范围裁切提取
2. **fan-out**：每个音频段独立发送给 ASR 服务，并行转写
3. **说话人重命名规则**：
   - 每段 ASR 结果中的 `spk_01`, `spk_02` 等标签
   - 合并时按分段序号加前缀：`p1_spk_01`, `p1_spk_02`, `p2_spk_01`...
   - `pN` 中 N 为该段在 fan-out 中的序号（从 1 开始）
4. **fan-in 合并**：所有分段完成后，按时间顺序合并 SRT，保持说话人前缀
5. **写入**：通过 Vault API 更新 conversation 的正式 ASR

### 决策 7：声纹聚类与匹配两阶段

**选择**：先跨分段声纹聚类（Step 4），再匹配用户声纹库（Step 5），分为独立两步。

**理由**：
- 聚类和匹配是独立的技术问题，拆分降低复杂度
- 聚类失败不影响 ASR 结果，只影响说话人标签合并
- 匹配步骤可以在声纹库更新后重跑

**Step 4 声纹聚类实现**：
- 从 Step 3 的 ASR 中提取每个 `pN_spk_N` 的特征片段音频
- 对特征片段计算声纹向量（embedding）
- 使用聚类算法（如 agglomerative clustering）对所有 `pN_spk_N` 向量聚类
- 输出：聚类映射表（如 `{p1_spk_01: cluster_0, p3_spk_02: cluster_0, p2_spk_01: cluster_1}`）
- 将同一 cluster 的说话人标签合并为统一标签

**Step 5 声纹匹配实现**：
- 输入：聚类后的声纹向量 + 聚类结果
- 与用户声纹库进行余弦相似度匹配
- 匹配成功（≥ threshold）：将说话人标签替换为已知姓名
- 匹配失败：添加新的说话人到声纹库，标签为 `unknown_N`
- 通过 Vault API 更新 conversation 的说话人信息

### 决策 8：DAG 引擎 — 线性 + fan-out/fan-in + 条件触发

**选择**：在线性 + fan-out/fan-in 基础上增加条件触发支持。

**理由**：
- Step 3 需要用户交互或策略触发，不能在 Step 2 完成后自动开始
- 需要 `queued_conditional` 状态表示"等待外部触发"

**步骤状态机扩展**：
```
Step: QUEUED → LEASED → RUNNING → SUCCEEDED / FAILED
            ↑
QUEUED_CONDITIONAL → (外部触发) → QUEUED
```

### 决策 9：SQLite WAL + jobs.db

**选择**：继续使用 SQLite WAL 模式，数据库从 tasks.db 升级为 jobs.db。

**理由**：
- 私有部署场景并发量低（< 10 Worker），SQLite 足够
- WAL 模式支持并发读写，不阻塞 Worker 拉取
- 无需引入 PostgreSQL 等外部依赖

**表结构**：jobs、job_steps、artifacts、attempts、workers 五张表。
- job_steps 增加 depends_on（JSON 数组）、shard_index、shard_total 字段支持 DAG
- job_steps 增加 `trigger_mode` 字段（`auto` / `manual`）支持条件触发

### 决策 10：Pull 模式 + 租约超时

**选择**：Worker 主动拉取步骤（Pull），拉取即获得租约，超时自动回收。

**理由**：
- Pull 模式让 Worker 自主控制节奏，避免过载
- 租约超时（step_lease_timeout_s）防止步骤悬挂
- 与现有 Worker 拉取模式一致，迁移成本低

**实现**：
- `GET /internal/steps/lease` 原子分配：SELECT + UPDATE 在同一事务
- 分配优先级：priority ASC → created_at ASC → resource_profile 匹配
- 租约超时后 Orchestrator 自动重置为 queued

### 决策 11：外部服务保护 — 令牌桶 + 熔断

**选择**：对 OpenRouter LLM 和 ASR 服务分别实施令牌桶限流 + 熔断器。

**理由**：
- 外部服务有并发限制，无保护会触发 429
- 不同服务的限流参数不同，需要 per-provider 配置
- 在 Orchestrator 层面控制，而非 Worker 各自为政

**实现**：
- Orchestrator 维护 per-provider 的 leased 步骤计数
- 熔断器状态：CLOSED → OPEN（连续 N 次失败）→ HALF_OPEN（冷却后探测）→ CLOSED
- Worker 侧实施指数退避重试（1s, 2s, 4s...，上限 60s）
- 分别配置 ASR 和 LLM 的并发上限与熔断参数

### 决策 12：分阶段落地策略

**选择**：渐进式落地，每阶段独立可交付。

| 阶段 | 内容 | 验收 |
|------|------|------|
| Phase 1a | Worker vault_data_path 配置 + 共享文件存储挂载 | Vault 出入网下降 70%+ |
| Phase 1b | Orchestrator + DAG + 步骤级状态机 + 重试 | 长任务成功率 ≥ 99% |
| Phase 1c | Step 1（预处理 ASR）+ Step 2（对话分段）实现 | 录音自动分段出 conversation |
| Phase 1d | Step 3（专业 ASR）+ Step 4/5（声纹）实现 | 专业转写 + 说话人识别 |
| Phase 2 | StorageClient 切 S3 兼容对象存储 | 去除共享 FS 依赖 |
| Phase 3 | SSE/WebSocket 推送 + 自动扩缩容 | 实时进度推送 |

**回滚策略**：
- 每阶段保留旧路径开关（`use_legacy_file_transfer=true`）
- 灰度切流：先 10% 任务走新路径，观察后全量
- 数据格式不变，回滚不影响已有数据

### 决策 13：旧 API 兼容层

**选择**：旧 `/ingest/tasks` 系列 API 保留但标记 deprecated，内部转发到 Orchestrator。

**实现**：
- 所有旧端点添加 `Deprecation: true` 响应头
- 旧端点内部映射到 Orchestrator 对应操作
- 旧 Worker 迁移完成后移除兼容层

## 模块结构

### Vault 侧

```
vault/src/hemory_vault/orchestrator/
├── __init__.py
├── models.py          # Job, JobStep, Artifact, Attempt, Worker 模型
├── db.py              # jobs.db 初始化、迁移、CRUD
├── engine.py          # DAG 引擎：步骤就绪判定、fan-out 展开、fan-in 收集、条件触发
├── scheduler.py       # 步骤调度：资源匹配、优先级排序、租约管理
├── api.py             # /api/jobs + /internal/workers + /internal/steps
├── profiles.py        # 资源档位与步骤类型注册（五步流水线 DAG 模板）
├── circuit_breaker.py # 外部服务熔断器（ASR + LLM 分别配置）
└── storage.py         # StorageClient 抽象层（fs:// + s3://）
```

### Worker 侧

```
worker/src/hemory_worker/
├── pipeline/
│   ├── preprocess.py      # Step 1: FFmpeg 转码 + VAD + 预处理 ASR（worker-preprocess 已实现）
│   ├── segmentation.py    # Step 2: LLM 对话分段 + conversation 创建
│   ├── professional_asr.py # Step 3: 专业 ASR fan-out + 说话人重命名 + fan-in 合并
│   ├── clustering.py      # Step 4: 声纹聚类
│   ├── matching.py        # Step 5: 声纹匹配
│   ├── asr.py             # PreprocessASRBackend 抽象接口（worker-preprocess 已实现）
│   ├── asr_apple.py       # Apple SFSpeechRecognizer 后端（worker-preprocess 已实现）
│   ├── vad.py             # VAD 引擎抽象（worker-preprocess 已实现）
│   └── srt.py             # SRT 生成与合并（worker-preprocess 已实现）
├── storage_client.py      # StorageClient（fs:// 直读写）
└── config.py              # 新增 vault_data_path、LLM 配置
```

## 与其他 Change 的关系

- `worker-preprocess`：Step 1 的预处理 ASR 实现，作为本 change 的前置，其产出的 SRT 是 Step 2 的输入
- `worker-task-processing`：需要适配新的步骤级 API（lease/complete/fail）和 StorageClient
- `worker-ops`：Worker 部署需挂载共享存储 volume + 配置 vault_data_path
- 其他 change 无直接冲突
