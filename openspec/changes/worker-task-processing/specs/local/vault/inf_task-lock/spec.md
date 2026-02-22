# spec.local.vault.inf_task-lock

> Vault 侧任务锁定机制

## ADDED Requirements

### Requirement: Vault SHALL 提供任务列表查询接口
Vault MUST 提供 `GET /ingest/tasks` API，返回待处理任务列表。

#### Scenario: 查询待处理任务
- **WHEN** Worker 调用 `GET /ingest/tasks?status=pending&limit=10`
- **THEN** Vault MUST 扫描所有用户的 audio 目录，返回状态为 `pending` 的任务，按优先级排序，最多返回 10 个

#### Scenario: 过滤已处理任务
- **WHEN** Vault 扫描 audio 目录
- **THEN** MUST 跳过状态为 `completed` 或 `processing`（且心跳未超时）的任务

#### Scenario: 优先级排序
- **WHEN** Vault 返回任务列表
- **THEN** MUST 按以下规则排序：1) 用户付费等级（从 user_id 查询），2) 上传时间（从 `sessionStartTime` 读取）

### Requirement: Vault SHALL 提供任务锁定接口
Vault MUST 提供 `POST /ingest/tasks/{task_id}/claim` API，允许 Worker 声明任务锁定。

#### Scenario: 成功锁定
- **WHEN** Worker 调用 `POST /ingest/tasks/{task_id}/claim` 且任务状态为 `pending`
- **THEN** Vault MUST 使用文件锁更新 audio metadata JSON，设置 `processing.status=processing`、`processing.worker_id=<worker_id>`、`processing.claimed_at=<timestamp>`、`processing.last_heartbeat=<timestamp>`，返回 200 和任务详情

#### Scenario: 锁定冲突
- **WHEN** Worker 调用 `POST /ingest/tasks/{task_id}/claim` 但任务状态为 `processing` 且心跳未超时
- **THEN** Vault MUST 返回 409 Conflict，响应包含当前持有锁的 `worker_id` 和 `last_heartbeat`

#### Scenario: 超时接管
- **WHEN** Worker 调用 `POST /ingest/tasks/{task_id}/claim` 且任务状态为 `processing` 但 `last_heartbeat` 超过 20 分钟
- **THEN** Vault MUST 允许接管，更新 `worker_id`、`claimed_at`、`last_heartbeat`，返回 200

### Requirement: Vault SHALL 提供心跳更新接口
Vault MUST 提供 `POST /ingest/tasks/{task_id}/heartbeat` API，允许 Worker 更新心跳时间戳。

#### Scenario: 更新心跳
- **WHEN** Worker 调用 `POST /ingest/tasks/{task_id}/heartbeat` 且 `worker_id` 匹配
- **THEN** Vault MUST 使用文件锁更新 `processing.last_heartbeat=<timestamp>`，返回 200

#### Scenario: Worker ID 不匹配
- **WHEN** Worker 调用 `POST /ingest/tasks/{task_id}/heartbeat` 但 `worker_id` 不匹配
- **THEN** Vault MUST 返回 403 Forbidden，Worker MUST 停止处理该任务

#### Scenario: 任务不存在
- **WHEN** Worker 调用 `POST /ingest/tasks/{task_id}/heartbeat` 但任务不存在
- **THEN** Vault MUST 返回 404 Not Found

### Requirement: Vault SHALL 提供任务完成接口
Vault MUST 提供 `POST /ingest/tasks/{task_id}/complete` API，允许 Worker 标记任务完成。

#### Scenario: 标记完成
- **WHEN** Worker 调用 `POST /ingest/tasks/{task_id}/complete` 且 `worker_id` 匹配
- **THEN** Vault MUST 使用文件锁更新 `processing.status=completed`、`processing.completed_at=<timestamp>`，返回 200

#### Scenario: 重复完成
- **WHEN** Worker 调用 `POST /ingest/tasks/{task_id}/complete` 但任务已为 `completed`
- **THEN** Vault MUST 返回 200（幂等），MUST NOT 报错

### Requirement: Vault SHALL 提供任务失败接口
Vault MUST 提供 `POST /ingest/tasks/{task_id}/fail` API，允许 Worker 标记任务失败。

#### Scenario: 标记失败
- **WHEN** Worker 调用 `POST /ingest/tasks/{task_id}/fail` 且 `worker_id` 匹配
- **THEN** Vault MUST 使用文件锁更新 `processing.status=failed`、`processing.error=<error_message>`、`processing.completed_at=<timestamp>`，返回 200

#### Scenario: 记录错误信息
- **WHEN** Worker 提交失败原因
- **THEN** Vault MUST 将错误信息写入 `processing.error` 字段，便于人工排查

### Requirement: Vault SHALL 使用文件锁保证并发安全
Vault MUST 使用 fcntl 文件锁保护 audio metadata JSON 的读写，防止并发更新冲突。

#### Scenario: 文件锁保护
- **WHEN** Vault 更新 audio metadata JSON
- **THEN** MUST 使用 `fcntl.flock(LOCK_EX)` 获取排他锁，读取-修改-写入后释放锁

#### Scenario: 锁超时
- **WHEN** 文件锁等待超过 5 秒
- **THEN** Vault MUST 返回 503 Service Unavailable，提示 Worker 稍后重试
