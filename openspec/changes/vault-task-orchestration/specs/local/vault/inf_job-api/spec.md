# spec.local.vault.inf_job-api

> 客户端任务创建、状态查询、取消 API（JWT 认证）

## ADDED Requirements

### Requirement: Vault SHALL 提供任务创建接口
Vault MUST 通过 `POST /api/jobs` 接收客户端的任务请求，创建 job 及其 DAG 步骤。

#### Scenario: 创建异步任务
- **WHEN** 客户端提交 type=transcription 的任务
- **THEN** MUST 返回 202，body 包含 job_id、status="pending"、poll_url
- **THEN** MUST 在 jobs.db 创建 job 记录及对应的 job_steps DAG

#### Scenario: 未知任务类型
- **WHEN** 客户端提交未注册的 type
- **THEN** MUST 返回 422，detail="Unknown job type: xxx"

#### Scenario: 认证
- **WHEN** 客户端未携带有效 JWT
- **THEN** MUST 返回 401

#### Scenario: user_id 绑定
- **WHEN** 客户端提交任务
- **THEN** MUST 从 JWT token 的 sub 字段提取 user_id，MUST NOT 允许客户端指定其他用户

#### Scenario: 用户并发限制
- **WHEN** 用户活跃 job 数达到 max_jobs_per_user
- **THEN** MUST 返回 429 Too Many Requests

### Requirement: Vault SHALL 提供任务状态查询接口（含步骤级进度）
Vault MUST 通过 `GET /api/jobs/{job_id}` 返回任务状态，包含各步骤进度。

#### Scenario: 查询存在的任务
- **WHEN** 客户端查询自己的任务
- **THEN** MUST 返回 200，包含 job_id、type、status、progress、current_step、steps 数组、created_at、error、result_uri

#### Scenario: steps 数组
- **WHEN** job 包含多个步骤
- **THEN** steps 数组 MUST 包含每个步骤的 name、status、progress
- **THEN** fan-out 步骤 MUST 显示 "progress": "3/5" 格式（已完成/总数）

#### Scenario: 查询不存在的任务
- **WHEN** job_id 不存在
- **THEN** MUST 返回 404

#### Scenario: 查询他人的任务
- **WHEN** JWT user_id 与 job 的 user_id 不匹配
- **THEN** MUST 返回 403

### Requirement: Vault SHALL 提供任务列表查询接口
Vault MUST 通过 `GET /api/jobs` 返回当前用户的任务列表。

#### Scenario: 按状态过滤
- **WHEN** 客户端请求 `GET /api/jobs?status=running`
- **THEN** MUST 只返回 status=running 的 job

#### Scenario: 分页
- **WHEN** 客户端请求 `GET /api/jobs?limit=20&offset=0`
- **THEN** MUST 返回分页结果，包含 jobs 数组和 total 总数

#### Scenario: 默认排序
- **WHEN** 未指定排序
- **THEN** MUST 按 created_at DESC 排序

### Requirement: Vault SHALL 提供任务取消接口
Vault MUST 通过 `POST /api/jobs/{job_id}/cancel` 取消任务。

#### Scenario: 取消排队中的任务
- **WHEN** job status 为 pending
- **THEN** MUST 返回 200，所有 queued 步骤标记 canceled

#### Scenario: 取消运行中的任务
- **WHEN** job status 为 running
- **THEN** MUST 标记 job status=canceled，停止后续步骤调度
- **THEN** 已 leased/running 的步骤 MUST 在 Worker 下次心跳时感知并停止
- **THEN** 已 succeeded 的步骤产物 MUST 保留

#### Scenario: 取消已终态的任务
- **WHEN** job status 为 succeeded、failed 或 canceled
- **THEN** MUST 返回 409 Conflict

### Requirement: Vault SHALL 提供步骤条件触发接口
Vault MUST 通过 `POST /api/jobs/{job_id}/trigger-step` 触发条件步骤执行。

#### Scenario: 触发 professional_asr 步骤
- **WHEN** 客户端调用 `POST /api/jobs/{job_id}/trigger-step?step=professional_asr`
- **AND** 该步骤当前为 queued_conditional
- **THEN** MUST 将该步骤变为 queued，开始调度
- **THEN** MUST 返回 200

#### Scenario: 触发已激活的步骤
- **WHEN** 步骤已为 queued 或更后续状态
- **THEN** MUST 返回幂等 200（不重复操作）

#### Scenario: 触发前置未完成的步骤
- **WHEN** 步骤的 depends_on 尚未全部 succeeded
- **THEN** MUST 返回 409 Conflict，detail="Dependency steps not completed"

#### Scenario: 触发不存在的步骤
- **WHEN** step 参数不匹配任何步骤 name
- **THEN** MUST 返回 404
