# spec.local.worker.ops_health

> Worker 健康检查：/health 端点深度依赖检查，统一格式

## ADDED Requirements

### Requirement: Worker 健康检查端点
Worker SHALL 提供 `GET /health` 端点，返回统一格式的健康状态。

#### Scenario: 健康检查响应格式
- **WHEN** 请求 `GET /health`
- **THEN** 返回 JSON 包含 `status`、`service`、`version`、`uptime_seconds`、`timestamp`、`checks` 字段

#### Scenario: 所有依赖正常
- **WHEN** 所有依赖检查通过
- **THEN** status 为 "healthy"

#### Scenario: 非关键依赖失败
- **WHEN** 仅 ffmpeg 检查失败
- **THEN** status 为 "degraded"

#### Scenario: 关键依赖失败
- **WHEN** vault_connectivity 检查失败
- **THEN** status 为 "unhealthy"

### Requirement: Vault 连通性检查
Worker SHALL 检查 Vault `/health` 端点的可达性。

#### Scenario: Vault 可达
- **WHEN** 请求 Vault `/health` 成功
- **THEN** checks.vault_connectivity.status 为 "healthy"，包含 latency_ms

#### Scenario: Vault 不可达
- **WHEN** 请求 Vault `/health` 失败或超时
- **THEN** checks.vault_connectivity.status 为 "unhealthy"，包含 error 信息

### Requirement: FFmpeg 检查
Worker SHALL 检查 FFmpeg 二进制的可用性。

#### Scenario: FFmpeg 可用
- **WHEN** 执行 `ffmpeg -version` 成功
- **THEN** checks.ffmpeg.status 为 "healthy"，包含版本信息

#### Scenario: FFmpeg 不可用
- **WHEN** 执行 `ffmpeg -version` 失败
- **THEN** checks.ffmpeg.status 为 "unhealthy"，error 为 "ffmpeg not found"

### Requirement: 检查隔离
每个依赖检查 SHALL 独立执行，单个检查失败不影响其他检查。

#### Scenario: 单个检查异常
- **WHEN** ffmpeg 检查抛出异常
- **THEN** vault_connectivity 检查仍正常执行并返回结果
