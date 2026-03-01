# spec.local.worker.ops_api

> Worker 运维 API：metrics 指标、任务队列查询、手动重试

## ADDED Requirements

### Requirement: Metrics 端点
Worker SHALL 提供 `GET /metrics` 端点，返回 TaskQueue 的运行指标。

#### Scenario: 获取指标
- **WHEN** 请求 `GET /metrics`
- **THEN** 返回 JSON 包含 `tasks_processed`、`tasks_failed`、`tasks_retried`、`queue_size`、`active_tasks` 等字段

#### Scenario: 空闲状态指标
- **WHEN** Worker 启动后无任务处理时请求 `GET /metrics`
- **THEN** `tasks_processed` 为 0，`queue_size` 为 0，`active_tasks` 为 0

### Requirement: 队列查询端点
Worker SHALL 提供 `GET /tasks/queue` 端点，返回当前排队中的任务信息。

#### Scenario: 有排队任务
- **WHEN** 队列中有 3 个待处理任务时请求 `GET /tasks/queue`
- **THEN** 返回 `queued_tasks` 为 3，`queue` 列表包含每个任务的基本信息

#### Scenario: 队列为空
- **WHEN** 队列中无任务时请求 `GET /tasks/queue`
- **THEN** 返回 `queued_tasks` 为 0，`queue` 为空列表

### Requirement: 当前任务查询端点
Worker SHALL 提供 `GET /tasks/current` 端点，返回正在处理的任务信息。

#### Scenario: 有正在处理的任务
- **WHEN** Worker 正在处理任务时请求 `GET /tasks/current`
- **THEN** 返回 `status` 为 "processing"，`current_task` 包含任务详情

#### Scenario: 无正在处理的任务
- **WHEN** Worker 空闲时请求 `GET /tasks/current`
- **THEN** 返回 `status` 为 "idle"，`current_task` 为 null

### Requirement: 手动重试端点
Worker SHALL 提供 `POST /tasks/{task_id}/retry` 端点，向 Vault 发送重试请求以重置失败任务状态。Worker 不在本地重新入队，而是通过 Vault API 重置任务状态，下次轮询时自然拉取。

#### Scenario: 重试成功
- **WHEN** 请求 `POST /tasks/{task_id}/retry`，且 Vault 成功重置该任务状态
- **THEN** 返回 200，body 包含 `{"status": "retried", "task_id": "<task_id>"}`

#### Scenario: 任务不存在
- **WHEN** 请求 `POST /tasks/{task_id}/retry`，且 Vault 返回 404
- **THEN** 返回 404，body 包含错误信息

#### Scenario: Vault 不可达
- **WHEN** 请求 `POST /tasks/{task_id}/retry`，但 Vault 连接失败
- **THEN** 返回 502，body 包含 `{"error": "vault_unreachable"}`
