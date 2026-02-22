# spec.local.router.ops_status-aggregation

> 服务状态聚合：Router 提供 /status 端点，聚合所有服务的健康状态

## ADDED Requirements

### Requirement: 聚合端点
Router SHALL 提供 `GET /status` 端点，聚合所有服务的健康状态。

#### Scenario: 成功聚合所有服务
- **WHEN** 请求 `GET /status`
- **THEN** 返回 200，包含 Router、Vault、Worker 的健康状态

#### Scenario: 部分服务不可达
- **WHEN** 请求 `GET /status` 且 Worker 不可达
- **THEN** 返回 200，Worker 状态标记为 unhealthy，包含错误信息

### Requirement: 并行探测
Router SHALL 并行请求各服务的 `/health` 端点，设置超时。

#### Scenario: 并行请求各服务
- **WHEN** 聚合健康状态
- **THEN** 同时发起对 Vault 和 Worker 的 `/health` 请求

#### Scenario: 超时保护
- **WHEN** 某服务 `/health` 超过 3 秒未响应
- **THEN** 标记该服务为 unhealthy，错误信息为 "timeout"

### Requirement: 响应格式
`GET /status` SHALL 返回统一的 JSON 格式。

#### Scenario: JSON 响应结构
- **WHEN** 请求 `GET /status`
- **THEN** 返回包含 `overall`、`timestamp`、`services`、`errors` 字段

#### Scenario: overall 状态计算
- **WHEN** 所有服务状态为 healthy
- **THEN** overall 为 "healthy"

#### Scenario: overall 状态降级
- **WHEN** 任一服务状态为 degraded
- **THEN** overall 为 "degraded"

#### Scenario: overall 状态不健康
- **WHEN** 任一服务状态为 unhealthy
- **THEN** overall 为 "unhealthy"

#### Scenario: 错误汇总
- **WHEN** 存在检查失败
- **THEN** errors 数组包含所有失败项，格式为 `{"service": "...", "check": "...", "error": "..."}`

### Requirement: 内容协商
`GET /status` SHALL 支持 JSON 和 HTML 两种输出格式。

#### Scenario: 查询参数指定格式
- **WHEN** 请求 `GET /status?format=json`
- **THEN** 返回 JSON 格式，Content-Type 为 application/json

#### Scenario: 查询参数指定 HTML
- **WHEN** 请求 `GET /status?format=html`
- **THEN** 返回 HTML 页面，Content-Type 为 text/html

#### Scenario: Accept header 协商
- **WHEN** 请求 `GET /status` 且 Accept 为 text/html
- **THEN** 返回 HTML 页面

#### Scenario: 默认返回 JSON
- **WHEN** 请求 `GET /status` 且无 format 参数，Accept 不是 text/html
- **THEN** 返回 JSON 格式

### Requirement: HTML 状态页面
HTML 页面 SHALL 自包含，无外部依赖，自动刷新。

#### Scenario: 自包含页面
- **WHEN** 返回 HTML 页面
- **THEN** CSS 和 JS 内联在 HTML 中，无外部资源引用

#### Scenario: 卡片式布局
- **WHEN** 渲染 HTML 页面
- **THEN** 每个服务显示为独立卡片，包含状态、版本、uptime、检查项

#### Scenario: 状态颜色指示
- **WHEN** 服务状态为 healthy
- **THEN** 卡片显示绿色

#### Scenario: 状态颜色降级
- **WHEN** 服务状态为 degraded
- **THEN** 卡片显示黄色

#### Scenario: 状态颜色不健康
- **WHEN** 服务状态为 unhealthy
- **THEN** 卡片显示红色

#### Scenario: 自动刷新
- **WHEN** HTML 页面加载
- **THEN** 每 15 秒通过 fetch 请求 `/status?format=json` 并更新 DOM

### Requirement: Vault 地址发现
Router SHALL 从 Redis 注册表获取 Vault 地址，fallback 到配置。

#### Scenario: 从 Redis 获取 Vault 地址
- **WHEN** 聚合健康状态
- **THEN** 优先从 Redis `vault_registry:{vault_id}` 获取 Vault endpoints

#### Scenario: Fallback 到配置
- **WHEN** Redis 不可用或无 Vault 注册信息
- **THEN** 使用 `VAULT_HEALTH_URL` 环境变量配置的地址

### Requirement: Worker 地址配置
Router SHALL 通过环境变量获取 Worker 地址。

#### Scenario: 从配置获取 Worker 地址
- **WHEN** 聚合健康状态
- **THEN** 使用 `WORKER_HEALTH_URL` 环境变量配置的地址

### Requirement: 无认证访问
`GET /status` SHALL 不需要认证，允许运维随时访问。

#### Scenario: 无需 Bearer Token
- **WHEN** 请求 `GET /status` 且无 Authorization header
- **THEN** 返回正常响应，不返回 401

### Requirement: 安全边界
`GET /status` SHALL 不暴露敏感信息。

#### Scenario: 不暴露密钥
- **WHEN** 返回状态信息
- **THEN** 不包含 Redis 密码、Azure key、API key 等敏感信息

#### Scenario: 错误信息脱敏
- **WHEN** 检查失败
- **THEN** 错误信息仅包含类型（如 "connection refused"），不包含堆栈或内部 IP
