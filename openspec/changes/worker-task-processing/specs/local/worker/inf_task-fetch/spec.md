# spec.local.worker.inf_task-fetch

> Worker 从 Vault 获取待处理任务的机制

## ADDED Requirements

### Requirement: Worker SHALL 定期轮询 Vault 获取待处理任务
Worker MUST 通过调用 Vault 的 `/ingest/tasks` API 获取待处理任务列表，而非直接扫描文件系统。

#### Scenario: 轮询间隔配置
- **WHEN** Worker 启动时
- **THEN** MUST 读取配置的轮询间隔（默认 10 秒），启动后台任务定期调用 `/ingest/tasks`

#### Scenario: 获取任务列表
- **WHEN** Worker 调用 `GET /ingest/tasks?status=pending&limit=10`
- **THEN** Vault MUST 返回待处理任务列表，按优先级排序（用户付费等级 > 上传时间）

#### Scenario: 空闲时轮询
- **WHEN** Worker 当前无任务处理且队列为空
- **THEN** MUST 立即发起轮询请求，无需等待下一个轮询周期

### Requirement: Worker SHALL 声明任务锁定
Worker MUST 在开始处理任务前调用 Vault 的 `/ingest/tasks/{task_id}/claim` API 声明锁定，防止其他 Worker 重复处理。

#### Scenario: 成功声明锁定
- **WHEN** Worker 调用 `POST /ingest/tasks/{task_id}/claim` 且任务状态为 `pending`
- **THEN** Vault MUST 将任务状态更新为 `processing`，记录 `worker_id` 和 `claimed_at` 时间戳，返回 200 和任务详情（audio 路径、元数据）

#### Scenario: 锁定冲突
- **WHEN** Worker 调用 `POST /ingest/tasks/{task_id}/claim` 但任务已被其他 Worker 锁定
- **THEN** Vault MUST 返回 409 Conflict，Worker MUST 放弃该任务并继续处理队列中的下一个任务

#### Scenario: 锁定超时接管
- **WHEN** Worker 调用 `POST /ingest/tasks/{task_id}/claim` 且任务状态为 `processing` 但 `last_heartbeat` 超时（超过 20 分钟）
- **THEN** Vault MUST 允许接管，更新 `worker_id` 为当前 Worker，重置 `claimed_at` 和 `last_heartbeat`，返回 200

### Requirement: Worker SHALL 定期发送心跳
Worker MUST 在处理任务期间定期调用 `/ingest/tasks/{task_id}/heartbeat` API 更新心跳时间戳，防止任务锁超时释放。

#### Scenario: 心跳间隔
- **WHEN** Worker 开始处理任务
- **THEN** MUST 启动后台线程，每 5 分钟调用一次 `/ingest/tasks/{task_id}/heartbeat`

#### Scenario: 心跳失败处理
- **WHEN** 心跳请求失败（网络错误或 Vault 返回 404）
- **THEN** Worker MUST 记录警告日志，继续处理任务，下次心跳周期重试

#### Scenario: 任务完成停止心跳
- **WHEN** Worker 完成任务处理（成功或失败）
- **THEN** MUST 停止心跳后台线程，调用 `/ingest/tasks/{task_id}/complete` 或 `/ingest/tasks/{task_id}/fail`

### Requirement: Worker SHALL 处理任务获取失败
Worker MUST 优雅处理 Vault API 调用失败，避免崩溃或无限重试。

#### Scenario: Vault 不可达
- **WHEN** 调用 `/ingest/tasks` 失败（网络错误、超时、5xx 错误）
- **THEN** Worker MUST 记录错误日志，等待下一个轮询周期重试，MUST NOT 崩溃

#### Scenario: 认证失败
- **WHEN** 调用 `/ingest/tasks` 返回 401 Unauthorized
- **THEN** Worker MUST 记录严重错误日志，停止轮询，等待人工介入修复配置

#### Scenario: 任务列表为空
- **WHEN** 调用 `/ingest/tasks` 返回空列表
- **THEN** Worker MUST 记录调试日志，等待下一个轮询周期，MUST NOT 视为错误
