# spec.local.worker.ops_integration-test

> Worker 集成测试：端到端处理链路验证

## ADDED Requirements

### Requirement: 端到端处理测试
集成测试 SHALL 验证完整处理链路：mock Vault 返回任务 → Worker 拉取 → 下载音频 → 预处理 → 提交结果。使用 pytest + httpx.AsyncClient 对 Worker FastAPI app 做 in-process 测试，mock Vault HTTP 接口。

#### Scenario: 正常处理流程
- **WHEN** mock Vault 返回一个待处理任务，且音频下载和结果提交均成功
- **THEN** Worker 完成任务处理，向 Vault 发送 complete 请求

#### Scenario: 音频下载失败
- **WHEN** mock Vault 返回任务，但音频下载端点返回 500
- **THEN** Worker 标记任务处理失败，触发重试逻辑

### Requirement: 锁定冲突测试
集成测试 SHALL 验证两个 Worker 同时 claim 同一任务时的冲突处理。

#### Scenario: 并发 claim 冲突
- **WHEN** 两个 Worker 实例同时尝试 claim 同一个任务
- **THEN** 仅一个 Worker 成功获取任务，另一个收到冲突响应并跳过该任务

### Requirement: 心跳持续性测试
集成测试 SHALL 验证长时间处理任务期间心跳持续发送。

#### Scenario: 处理期间心跳发送
- **WHEN** 任务处理耗时超过心跳间隔（60s）
- **THEN** Worker 在处理期间持续向 Vault 发送心跳，间隔不超过心跳周期

### Requirement: 失败重试测试
集成测试 SHALL 验证任务处理失败后的重试机制。

#### Scenario: 重试后成功
- **WHEN** 任务处理第一次失败，第二次成功
- **THEN** TaskQueue 自动重试，最终任务标记为 completed

#### Scenario: 重试耗尽后失败
- **WHEN** 任务处理连续失败超过最大重试次数
- **THEN** Worker 向 Vault 发送 fail 请求，任务标记为 failed
