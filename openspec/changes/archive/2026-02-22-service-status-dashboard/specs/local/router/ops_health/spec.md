# spec.local.router.ops_health

> 健康检查与可观测：/health 端点深度依赖检查

## MODIFIED Requirements

### Requirement: Router 健康检查端点
Router SHALL 提供 `GET /health` 端点，深度检查所有依赖服务的连通性和延迟，返回统一格式。

#### Scenario: 健康检查响应格式
- **WHEN** 请求 `GET /health`
- **THEN** 返回 JSON 包含 `status`、`service`、`version`、`uptime_seconds`、`timestamp`、`checks` 字段

#### Scenario: 所有依赖正常
- **WHEN** 所有依赖检查通过
- **THEN** status 为 "healthy"

#### Scenario: 非关键依赖失败
- **WHEN** 仅 azure_storage 或 supabase 等非关键依赖检查失败
- **THEN** status 为 "degraded"

#### Scenario: 关键依赖失败
- **WHEN** Redis 检查失败
- **THEN** status 为 "unhealthy"

### Requirement: Redis 检查
Router SHALL 检查 Redis 连通性。

#### Scenario: Redis 正常
- **WHEN** Redis PING 成功
- **THEN** checks.redis.status 为 "healthy"，包含 latency_ms

#### Scenario: Redis 不可达
- **WHEN** Redis PING 失败或超时
- **THEN** checks.redis.status 为 "unhealthy"，包含 error 信息

### Requirement: Azure Storage 检查
Router SHALL 检查 Azure Storage 连通性。

#### Scenario: Azure Storage 正常
- **WHEN** Azure Storage container 存在性检查成功
- **THEN** checks.azure_storage.status 为 "healthy"，包含 latency_ms

#### Scenario: Azure Storage 未配置
- **WHEN** Azure Storage account_key 未配置
- **THEN** checks.azure_storage.status 为 "unhealthy"，error 为 "not configured"

#### Scenario: Azure Storage 不可达
- **WHEN** Azure Storage 连接失败
- **THEN** checks.azure_storage.status 为 "unhealthy"，包含 error 信息

### Requirement: Azure Speech 检查
Router SHALL 检查 Azure Speech 配置有效性。

#### Scenario: Azure Speech 已配置
- **WHEN** Azure Speech key 和 region 已配置
- **THEN** checks.azure_speech.status 为 "healthy"

#### Scenario: Azure Speech 未配置
- **WHEN** Azure Speech key 未配置
- **THEN** checks.azure_speech.status 为 "unhealthy"，error 为 "not configured"

### Requirement: Supabase 检查
Router SHALL 检查 Supabase 连通性。

#### Scenario: Supabase 正常
- **WHEN** Supabase URL 和 key 已配置且连接成功
- **THEN** checks.supabase.status 为 "healthy"，包含 latency_ms

#### Scenario: Supabase 未配置
- **WHEN** Supabase URL 未配置
- **THEN** checks.supabase.status 为 "unhealthy"，error 为 "not configured"

### Requirement: OpenRouter LLM 检查
Router SHALL 检查 OpenRouter LLM API 可达性。

#### Scenario: OpenRouter 正常
- **WHEN** OpenRouter API key 已配置且 API 可达
- **THEN** checks.openrouter_llm.status 为 "healthy"，包含 latency_ms

#### Scenario: OpenRouter 未配置
- **WHEN** OpenRouter API key 未配置
- **THEN** checks.openrouter_llm.status 为 "unhealthy"，error 为 "not configured"

### Requirement: 检查隔离
每个依赖检查 SHALL 独立执行，单个检查失败不影响其他检查。

#### Scenario: 单个检查异常
- **WHEN** Redis 检查抛出异常
- **THEN** 其他检查（azure_storage、supabase 等）仍正常执行并返回结果

### Requirement: Uptime 追踪
Router SHALL 追踪服务启动时间，在 `/health` 中返回 uptime。

#### Scenario: 返回 uptime
- **WHEN** 请求 `GET /health`
- **THEN** uptime_seconds 为服务启动至今的秒数

### Requirement: 就绪检查
Router SHALL 保留 `GET /ready` 端点作为轻量级就绪检查。

#### Scenario: 就绪检查
- **WHEN** 请求 `GET /ready`
- **THEN** 返回 `{"status": "ready"}`，不执行深度检查
