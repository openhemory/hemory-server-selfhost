# Tasks: Vault 长任务编排与高 I/O 优化

## Phase 1a — 存储直连

### 1. StorageClient 抽象层
- [x] 1.1 创建 `orchestrator/storage.py`，定义 StorageClient 接口（read/write/exists）
- [x] 1.2 实现 FsStorageBackend（`fs://` scheme，直接 Path 操作）
- [x] 1.3 实现 URI 解析工具（parse scheme、path 提取）
- [ ] 1.4 Worker 侧集成 StorageClient，替换 HTTP 文件下载（→ worker-task-processing change）
- [x] 1.5 Docker volume 配置：vault_data 挂载到 Worker 容器

### 2. Artifact URI 规范
- [x] 2.1 定义 Artifact 模型（artifact_id、step_id、name、uri、content_hash、size_bytes）
- [x] 2.2 finalize 端点生成原始音频的 `fs://` artifact URI
- [ ] 2.3 Worker 读取音频改为通过 StorageClient + artifact URI（→ worker-task-processing change）

## Phase 1b — Orchestrator 核心

### 3. 数据模型
- [x] 3.1 创建 `orchestrator/__init__.py` 模块骨架
- [x] 3.2 创建 `orchestrator/models.py`：Job、JobStep、Artifact、Attempt、Worker Pydantic 模型
- [x] 3.3 定义状态枚举：JobStatus（pending/running/succeeded/failed/canceled）、StepStatus（queued/leased/running/succeeded/failed/canceled）

### 4. 数据库（jobs.db）
- [x] 4.1 创建 `orchestrator/db.py`：init_jobs_db（SQLite WAL 模式）
- [x] 4.2 实现 jobs 表 CRUD（insert_job、get_job、update_job_status、list_jobs_by_user）
- [x] 4.3 实现 job_steps 表 CRUD（insert_step、get_step、update_step_status、list_steps_by_job）
- [x] 4.4 实现 artifacts 表 CRUD（insert_artifact、get_artifacts_by_step）
- [x] 4.5 实现 attempts 表 CRUD（insert_attempt、list_attempts_by_step）
- [x] 4.6 实现 workers 表 CRUD（复用现有逻辑，增加 active_steps 跟踪）
- [x] 4.7 实现原子 lease 查询（SELECT + UPDATE 同一事务，按 priority + created_at 排序）

### 5. 资源档位与步骤类型注册
- [x] 5.1 创建 `orchestrator/profiles.py`：STEP_TYPE_REGISTRY（preprocess、asr_segment、merge、voiceprint 等）
- [x] 5.2 定义资源档位排序与匹配逻辑（profile_rank、profile_gte）

### 6. DAG 引擎
- [x] 6.1 创建 `orchestrator/engine.py`：OrchestratorEngine 类
- [x] 6.2 实现 DAG 模板注册（job type → 步骤列表 + 依赖关系）
- [x] 6.3 实现 create_job_dag：根据 job type 生成 job + steps 记录
- [x] 6.4 实现步骤就绪判定：check_ready_steps（所有 depends_on 均 succeeded）
- [x] 6.5 实现 fan-out 展开：on_step_complete 检测 fan-out 触发，动态创建分片步骤
- [x] 6.6 实现 fan-in 收集：所有分片 succeeded 后将 merge 步骤置为 queued
- [x] 6.7 实现 job 完成/失败判定：所有步骤 succeeded → job succeeded；任一步骤 failed 且不可重试 → job failed
- [x] 6.8 实现 job 级进度计算：succeeded_steps / total_steps

### 7. 步骤调度器
- [x] 7.1 创建 `orchestrator/scheduler.py`：StepScheduler 类
- [x] 7.2 实现 lease_next_step：资源匹配 + 优先级排序 + 原子分配
- [x] 7.3 实现 complete_step：更新状态 + 记录 artifact + 释放 slot + 触发 engine
- [x] 7.4 实现 fail_step：重试逻辑（retryable → requeue，否则 fail）+ 释放 slot + 触发 engine
- [x] 7.5 实现 cancel_job：标记 job canceled + 停止后续步骤调度
- [x] 7.6 实现后台清理循环：租约超时回收、Worker 心跳超时检测

### 8. 外部云保护
- [x] 8.1 创建 `orchestrator/circuit_breaker.py`：CircuitBreaker 类
- [x] 8.2 实现令牌桶限流：per-provider leased 步骤计数
- [x] 8.3 实现熔断状态机：CLOSED → OPEN → HALF_OPEN → CLOSED
- [x] 8.4 在 StepScheduler.lease_next_step 中集成限流和熔断检查

### 9. Worker 池管理
- [x] 9.1 实现 WorkerPool（复用现有逻辑，适配步骤级 active_steps）
- [x] 9.2 实现心跳响应中的 cancel_steps 通知
- [x] 9.3 实现 Worker 注销（优雅退出 + 步骤重分配）

### 10. 配置扩展
- [x] 10.1 VaultConfig 新增 orchestrator 配置字段（jobs_db_path、max_concurrent_jobs_global、max_jobs_per_user、step_lease_timeout_s 等）
- [x] 10.2 VaultConfig 新增外部云保护配置（azure_asr_max_concurrent、circuit_breaker_threshold、circuit_breaker_cooldown_s）

### 11. API 层
- [x] 11.1 创建 `orchestrator/api.py`
- [x] 11.2 实现 `POST /api/jobs`（JWT 认证，创建 job + DAG）
- [x] 11.3 实现 `GET /api/jobs/{job_id}`（步骤级进度）
- [x] 11.4 实现 `GET /api/jobs`（列表查询，分页，按状态过滤）
- [x] 11.5 实现 `POST /api/jobs/{job_id}/cancel`
- [x] 11.6 实现 `POST /internal/workers/register`（共享密钥认证）
- [x] 11.7 实现 `POST /internal/workers/{id}/heartbeat`（含 cancel_steps 响应）
- [x] 11.8 实现 `DELETE /internal/workers/{id}`
- [x] 11.9 实现 `GET /internal/steps/lease`
- [x] 11.10 实现 `POST /internal/steps/{id}/progress`
- [x] 11.11 实现 `POST /internal/steps/{id}/complete`
- [x] 11.12 实现 `POST /internal/steps/{id}/fail`

### 12. 应用集成
- [x] 12.1 在 create_app() 中初始化 Orchestrator（db、engine、scheduler、worker_pool）
- [x] 12.2 修改 lifespan：启动时 bootstrap + 后台清理循环，关闭时优雅停止
- [x] 12.3 挂载 orchestrator router
- [x] 12.4 旧 `/ingest/tasks` 端点添加 Deprecation 头（保留现有兼容层）

### 13. 测试
- [x] 13.1 StorageClient 单元测试（fs:// 读写、URI 解析）
- [x] 13.2 jobs.db CRUD 单元测试
- [x] 13.3 DAG 引擎单元测试（步骤就绪、fan-out 展开、fan-in 收集、job 完成/失败判定）
- [x] 13.4 StepScheduler 单元测试（lease、complete、fail、cancel、超时回收）
- [x] 13.5 CircuitBreaker 单元测试（限流、熔断状态转换）
- [x] 13.6 API 集成测试（client-facing + internal）
- [x] 13.7 旧 API 兼容层测试（Deprecation 头）
- [x] 13.8 回归测试：确保现有 test_task_management 等测试通过
