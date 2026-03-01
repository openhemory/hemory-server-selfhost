# spec.local.vault.inf_worker-api

> Worker 注册、心跳、步骤领取/进度/完成/失败（共享密钥认证）

## ADDED Requirements

### Requirement: Vault SHALL 管理 Worker 注册
Vault MUST 通过 `/internal/workers/register` 接收 Worker 注册，维护 Worker 池。

#### Scenario: 首次注册
- **WHEN** Worker 调用 `POST /internal/workers/register`
- **THEN** MUST 在 workers 表创建记录，status=idle，available_slots=max_concurrent_tasks

#### Scenario: 重复注册
- **WHEN** 已注册的 worker_id 再次注册
- **THEN** MUST 更新 capabilities、hardware 等字段，重置 status=idle

#### Scenario: 注册验证
- **WHEN** Worker 注册时
- **THEN** MUST 验证 resource_profile 在 resource_profiles_order 中存在
- **THEN** MUST 验证 capabilities 中的每个 step_type 在注册表中存在
- **THEN** MUST 验证 max_concurrent_tasks >= 1

#### Scenario: 认证
- **WHEN** 请求未携带有效 X-Ingest-Secret
- **THEN** MUST 返回 401

### Requirement: Vault SHALL 通过心跳管理 Worker 状态
Vault MUST 通过心跳更新 Worker 状态和可用 slot。

#### Scenario: 心跳更新
- **WHEN** Worker 调用 `POST /internal/workers/{worker_id}/heartbeat`
- **THEN** MUST 更新 last_heartbeat、available_slots、active_steps、memory_usage、gpu_usage

#### Scenario: Worker 状态推导
- **WHEN** available_slots > 0 → status=idle
- **WHEN** available_slots == 0 → status=busy

#### Scenario: 心跳超时
- **WHEN** Worker 超过 worker_heartbeat_timeout_s 未发送心跳
- **THEN** MUST 标记 status=offline
- **THEN** MUST 将其 leased/running 步骤交由 Orchestrator 重分配

#### Scenario: 未注册 Worker 心跳
- **WHEN** 未注册的 worker_id 发送心跳
- **THEN** MUST 返回 404，Worker 应重新注册

#### Scenario: 任务取消通知
- **WHEN** Worker 心跳时其 active_steps 中有已 canceled 的步骤
- **THEN** 心跳响应 MUST 包含 cancel_steps 列表，Worker 应停止这些步骤

### Requirement: Vault SHALL 提供步骤领取接口（Pull 模式）
Vault MUST 通过 `GET /internal/steps/lease` 为 Worker 分配步骤。

#### Scenario: 有匹配步骤
- **WHEN** Worker 请求 lease 且队列中有匹配步骤
- **THEN** MUST 返回 200 + 步骤详情（step_id、job_id、type、params、input_artifacts）
- **THEN** MUST 原子更新 step.status=leased、step.worker_id、worker.available_slots -= 1

#### Scenario: 无匹配步骤
- **WHEN** 无匹配步骤
- **THEN** MUST 返回 204 No Content

#### Scenario: Worker 已满
- **WHEN** Worker available_slots == 0
- **THEN** MUST 返回 204

#### Scenario: 步骤已被取消
- **WHEN** 分配瞬间步骤被取消
- **THEN** MUST 跳过，尝试分配下一个

#### Scenario: input_artifacts 传递
- **WHEN** 步骤有上游依赖
- **THEN** lease 响应 MUST 包含 input_artifacts 数组，每项含 name 和 uri

### Requirement: Vault SHALL 接收步骤进度和结果
Vault MUST 通过 Internal API 接收 Worker 的进度上报和最终结果。

#### Scenario: 进度上报
- **WHEN** Worker 调用 `POST /internal/steps/{step_id}/progress`
- **THEN** MUST 更新 step.progress 和 step.updated_at
- **THEN** MUST 触发 job 级进度重算

#### Scenario: 步骤完成
- **WHEN** Worker 调用 `POST /internal/steps/{step_id}/complete`
- **THEN** MUST 更新 step.status=succeeded、记录 output_artifacts
- **THEN** MUST 释放 worker.available_slots += 1
- **THEN** MUST 触发 Orchestrator 检查下游步骤是否就绪

#### Scenario: 步骤失败（可重试）
- **WHEN** Worker 调用 fail 且 retryable=true 且 retry_count < max_retries
- **THEN** MUST 重置 step.status=queued、retry_count += 1、释放 slot

#### Scenario: 步骤失败（不可重试）
- **WHEN** retryable=false 或 retry_count >= max_retries
- **THEN** MUST 标记 step.status=failed、释放 slot
- **THEN** MUST 触发 Orchestrator 判定 job 是否整体失败

#### Scenario: Worker 身份验证
- **WHEN** Worker 提交结果但 step.worker_id 不匹配
- **THEN** MUST 返回 403 Forbidden

### Requirement: Vault SHALL 提供 Worker 注销接口
Vault MUST 通过 `DELETE /internal/workers/{worker_id}` 支持 Worker 优雅退出。

#### Scenario: 优雅注销
- **WHEN** Worker 调用 DELETE 且无 active_steps
- **THEN** MUST 从 workers 表删除，返回 200

#### Scenario: 带活跃步骤注销
- **WHEN** Worker 调用 DELETE 且有 active_steps
- **THEN** MUST 将其步骤重置为 queued（retryable）或 failed
- **THEN** MUST 从 workers 表删除
