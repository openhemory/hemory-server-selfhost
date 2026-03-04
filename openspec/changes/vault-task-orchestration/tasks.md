# Tasks: Vault 任务编排与五步音频处理流水线

## Phase 1a — 存储直连

### 1. StorageClient 抽象层
- [x] 1.1 创建 `orchestrator/storage.py`，定义 StorageClient 接口（read/write/exists）
- [x] 1.2 实现 FsStorageBackend（`fs://` scheme，直接 Path 操作）
- [x] 1.3 实现 URI 解析工具（parse scheme、path 提取）
- [ ] ~~1.4 Worker 侧集成 StorageClient + vault_data_path 配置~~ → 延后到 Worker 功能开发时实现
- [x] 1.5 Docker volume 配置：vault_data 挂载到 Worker 容器

### 2. Artifact URI 规范
- [x] 2.1 定义 Artifact 模型（artifact_id、step_id、name、uri、content_hash、size_bytes）
- [x] 2.2 finalize 端点生成原始音频的 `fs://` artifact URI
- [ ] ~~2.3 Worker 读取音频改为通过 StorageClient + artifact URI~~ → 延后到 Worker 功能开发时实现

## Phase 1b — Orchestrator 核心（Vault 侧）

### 3. 数据模型
- [x] 3.1 创建 `orchestrator/__init__.py` 模块骨架
- [x] 3.2 创建 `orchestrator/models.py`：Job、JobStep、Artifact、Attempt、Worker Pydantic 模型
- [x] 3.3 StepStatus 枚举新增 `queued_conditional`；JobStep 新增 `trigger_mode` 字段

### 4. 数据库（jobs.db）
- [x] 4.1 创建 `orchestrator/db.py`：init_jobs_db（SQLite WAL 模式）
- [x] 4.2 实现 jobs 表 CRUD
- [x] 4.3 实现 job_steps 表 CRUD
- [x] 4.3.1 job_steps 增加 trigger_mode 列 + insert/batch/row_to_step 适配
- [x] 4.4 实现 artifacts 表 CRUD
- [x] 4.5 实现 attempts 表 CRUD
- [x] 4.6 实现 workers 表 CRUD
- [x] 4.7 实现原子 lease 查询

### 5. 资源档位与步骤类型注册
- [x] 5.1 更新 `orchestrator/profiles.py`：STEP_TYPE_REGISTRY 注册五步流水线类型 + provider 配置（openrouter_llm、asr_service）
- [x] 5.2 定义资源档位排序与匹配逻辑

### 6. DAG 引擎
- [x] 6.1 创建 `orchestrator/engine.py`：OrchestratorEngine 类
- [x] 6.2 注册 `audio_processing` 五步流水线 DAG 模板（含 trigger_mode=manual）
- [x] 6.3 create_job_dag 支持 trigger_mode：manual → 初始状态 queued_conditional
- [x] 6.4 实现步骤就绪判定：check_ready_steps（含 queued_conditional 支持）
- [x] 6.5 实现条件触发：trigger_step（queued_conditional → queued）
- [x] 6.6 实现 fan-out 展开（Step 3 专业 ASR 按 conversation 分片）
- [x] 6.7 实现 fan-in 收集
- [x] 6.8 更新 job 完成判定：queued_conditional 及其下游步骤视为可选
- [x] 6.9 更新 job 级进度计算：排除 queued_conditional 及下游

### 7. 步骤调度器
- [x] 7.1 创建 `orchestrator/scheduler.py`
- [x] 7.2 实现 lease_next_step
- [x] 7.3 实现 complete_step
- [x] 7.4 实现 fail_step
- [x] 7.5 实现 cancel_job
- [x] 7.6 实现后台清理循环

### 8. 外部服务保护
- [x] 8.1 创建 `orchestrator/circuit_breaker.py`
- [x] 8.2 注册 per-provider 熔断器：azure_asr + asr_service + openrouter_llm
- [x] 8.3 实现熔断状态机
- [x] 8.4 在 StepScheduler 中集成限流和熔断检查

### 9. Worker 池管理
- [x] 9.1 实现 WorkerPool
- [x] 9.2 实现心跳响应中的 cancel_steps 通知
- [x] 9.3 实现 Worker 注销

### 10. 配置扩展
- [x] 10.1 VaultConfig 新增 orchestrator 配置字段
- [x] 10.2 VaultConfig 新增 ASR service 限流配置（asr_service_max_concurrent 等）
- [x] 10.3 VaultConfig 新增 LLM 限流配置（llm_max_concurrent、llm_circuit_breaker_threshold、llm_circuit_breaker_cooldown_s）
- [ ] ~~10.4 WorkerConfig 新增 vault_data_path 配置~~ → 延后到 Worker 功能开发时实现
- [ ] ~~10.5 WorkerConfig 新增 LLM 配置~~ → 延后到 Worker 功能开发时实现

### 11. API 层
- [x] 11.1 创建 `orchestrator/api.py`
- [x] 11.2 实现 `POST /api/jobs`
- [x] 11.3 实现 `GET /api/jobs/{job_id}`（含 steps[].trigger_mode）
- [x] 11.4 实现 `GET /api/jobs`
- [x] 11.5 实现 `POST /api/jobs/{job_id}/cancel`
- [x] 11.6 实现 `POST /api/jobs/{job_id}/trigger-step`（条件触发 API）
- [x] 11.7 实现 `POST /internal/workers/register`
- [x] 11.8 实现 `POST /internal/workers/{id}/heartbeat`
- [x] 11.9 实现 `DELETE /internal/workers/{id}`
- [x] 11.10 实现 `GET /internal/steps/lease`
- [x] 11.11 实现 `POST /internal/steps/{id}/progress`
- [x] 11.12 实现 `POST /internal/steps/{id}/complete`
- [x] 11.13 实现 `POST /internal/steps/{id}/fail`

### 12. 应用集成
- [x] 12.1 在 create_app() 中初始化 Orchestrator + 注册三个熔断器
- [x] 12.2 修改 lifespan
- [x] 12.3 挂载 orchestrator router
- [x] 12.4 旧 `/ingest/tasks` 端点添加 Deprecation 头
- [x] 12.5 finalize 中 job type 改为 `audio_processing`

## Phase 1c — Step 1 & Step 2 实现（Worker 侧，延后）

> 以下任务延后到 Worker 功能开发时实现。Vault 侧已准备就绪。

### 13. Step 1: 预处理 ASR 集成（Worker 侧）
> 预处理 ASR 核心实现由 worker-preprocess change 完成。此处仅需集成到步骤级 API。
- [ ] 13.1 Worker pipeline 适配步骤级 API（lease/progress/complete/fail），替换旧 task API
- [ ] 13.2 集成 StorageClient，从 fs://vault_data 直读原始音频（替换 HTTP 下载）
- [ ] 13.3 预处理 SRT 直写入 fs://vault_data 对应目录
- [ ] 13.4 步骤完成后上报 output_artifacts（SRT 的 fs:// URI）

### 14. Step 2: 对话分段（Worker 侧）
- [ ] 14.1 创建 `worker/src/hemory_worker/pipeline/segmentation.py`
- [ ] 14.2 读取 Step 1 输出的 SRT + 录音元数据
- [ ] 14.3 将时间线 ASR 文本按时间窗口分批发送给 LLM
- [ ] 14.4 实现分段 Prompt：识别对话场景切换、生成标题和摘要
- [ ] 14.5 解析 LLM 返回的结构化 JSON（start_time、end_time、title、summary）
- [ ] 14.6 调用 Vault API（POST /ingest/transcription）创建每个 conversation
- [ ] 14.7 步骤完成后上报 output_artifacts（conversation ID 列表）

## Phase 1d — Step 3, 4, 5 实现（Worker 侧，延后）

### 15. Step 3: 专业 ASR 转写（Worker 侧）
- [ ] 15.1 创建 `worker/src/hemory_worker/pipeline/professional_asr.py`
- [ ] 15.2 根据 conversation 时间范围，从 audio 时间线动态提取多段音频（FFmpeg 时间裁切）
- [ ] 15.3 fan-out 并行发送给 ASR 服务转写
- [ ] 15.4 每段 ASR 结果包含说话人标记（spk_01, spk_02...）
- [ ] 15.5 合并时按分段序号重命名说话人：pN_spk_M
- [ ] 15.6 fan-in 合并生成 conversation 正式 ASR SRT
- [ ] 15.7 通过 Vault API 更新 conversation 的 SRT

### 16. Step 4: 声纹聚类（Worker 侧）
- [ ] 16.1 创建 `worker/src/hemory_worker/pipeline/clustering.py`
- [ ] 16.2 从 Step 3 的 ASR 中提取每个 pN_spk_N 的特征片段音频
- [ ] 16.3 计算声纹向量（embedding）
- [ ] 16.4 使用 agglomerative clustering 对所有 pN_spk_N 向量聚类
- [ ] 16.5 输出聚类映射表，合并同一 cluster 的说话人标签

### 17. Step 5: 声纹匹配（Worker 侧）
- [ ] 17.1 创建 `worker/src/hemory_worker/pipeline/matching.py`
- [ ] 17.2 将聚类后的声纹向量与用户声纹库进行余弦相似度匹配
- [ ] 17.3 匹配成功：替换说话人标签为已知姓名
- [ ] 17.4 匹配失败：添加新说话人到声纹库
- [ ] 17.5 通过 Vault API 更新 conversation 的说话人信息

## Phase 1 — 测试

### 18. 单元测试
- [x] 18.1 StorageClient 单元测试
- [x] 18.2 jobs.db CRUD 单元测试
- [ ] 18.3 DAG 引擎单元测试（含条件触发、五步 DAG 生成）→ 待补充
- [x] 18.4 StepScheduler 单元测试
- [x] 18.5 CircuitBreaker 单元测试
- [ ] 18.6 对话分段模块单元测试 → 延后到 Worker 功能开发时
- [ ] 18.7 说话人重命名逻辑单元测试 → 延后到 Worker 功能开发时
- [ ] 18.8 声纹聚类单元测试 → 延后到 Worker 功能开发时

### 19. 集成测试
- [x] 19.1 API 集成测试（client-facing + internal）
- [ ] 19.2 trigger-step API 集成测试 → 待补充
- [x] 19.3 旧 API 兼容层测试
- [x] 19.4 回归测试（110 tests passed）
- [ ] 19.5 五步流水线端到端集成测试 → 延后到 Worker 功能开发时
