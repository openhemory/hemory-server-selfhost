# spec.local.vault.ops_health

> Vault 健康检查：/health 端点深度依赖检查，统一格式

## ADDED Requirements

### Requirement: Vault 健康检查端点
Vault SHALL 提供 `GET /health` 端点，返回统一格式的健康状态。

#### Scenario: 健康检查响应格式
- **WHEN** 请求 `GET /health`
- **THEN** 返回 JSON 包含 `status`、`service`、`version`、`uptime_seconds`、`timestamp`、`checks` 字段

#### Scenario: 所有依赖正常
- **WHEN** 所有依赖检查通过
- **THEN** status 为 "healthy"

#### Scenario: 非关键依赖失败
- **WHEN** 仅 voiceprint_model 或 jwt_verifier 检查失败
- **THEN** status 为 "degraded"

#### Scenario: 关键依赖失败
- **WHEN** storage 检查失败
- **THEN** status 为 "unhealthy"

### Requirement: Storage 检查
Vault SHALL 检查本地文件系统存储的可写性和磁盘空间。

#### Scenario: Storage 可写
- **WHEN** 写入测试文件成功
- **THEN** checks.storage.status 为 "healthy"

#### Scenario: Storage 不可写
- **WHEN** 写入测试文件失败
- **THEN** checks.storage.status 为 "unhealthy"，包含 error 信息

#### Scenario: 磁盘空间信息
- **WHEN** storage 检查成功
- **THEN** checks.storage 包含 `disk_free_gb` 字段

### Requirement: Voiceprint Model 检查
Vault SHALL 检查声纹模型加载状态。

#### Scenario: 模型已加载
- **WHEN** voiceprint 模型已加载到内存
- **THEN** checks.voiceprint_model.status 为 "healthy"

#### Scenario: 模型未加载
- **WHEN** voiceprint 模型未加载
- **THEN** checks.voiceprint_model.status 为 "unhealthy"，error 为 "model not loaded"

#### Scenario: Voiceprint 已禁用
- **WHEN** voiceprint_enabled 配置为 false
- **THEN** checks.voiceprint_model.status 为 "healthy"，附加 "disabled" 说明

### Requirement: JWT Verifier 检查
Vault SHALL 检查 Router JWKS 端点的可达性。

#### Scenario: JWKS 可达
- **WHEN** 请求 Router JWKS URL 成功
- **THEN** checks.jwt_verifier.status 为 "healthy"，包含 latency_ms

#### Scenario: JWKS 不可达
- **WHEN** 请求 Router JWKS URL 失败或超时
- **THEN** checks.jwt_verifier.status 为 "unhealthy"，包含 error 信息

#### Scenario: JWT 认证已禁用
- **WHEN** jwt_auth_enabled 配置为 false
- **THEN** checks.jwt_verifier.status 为 "healthy"，附加 "disabled" 说明

### Requirement: Conversation 统计
Vault SHALL 在健康检查中返回 conversation 数量统计。

#### Scenario: 返回 conversation 数量
- **WHEN** 请求 `GET /health`
- **THEN** 返回 `conversation_count` 字段

### Requirement: 检查隔离
每个依赖检查 SHALL 独立执行，单个检查失败不影响其他检查。

#### Scenario: 单个检查异常
- **WHEN** jwt_verifier 检查抛出异常
- **THEN** 其他检查（storage、voiceprint_model）仍正常执行并返回结果
