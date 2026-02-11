# spec.domain.auth.session-validation (delta)

> Router 提供 session 有效性验证接口，供 Vault 等下游服务在关键操作时回调确认 session 未被撤销

## Actors

| 端 | 职责 |
|----|------|
| **router** | 提供 session validate 接口，查询 Redis 中 session 状态 |
| **vault** | 在写操作时可选地回调 Router 验证 session 有效性 |

## API Contract

| 接口 | 方法 | 认证 |
|------|------|------|
| `/api/v1/auth/session/validate` | POST | X-Service-Token |

## ADDED Requirements

### Requirement: Session Validate 接口
Router SHALL 提供 HTTP 接口供下游服务验证 session 是否仍然有效。

#### Scenario: Session 有效
- **WHEN** Vault 发送 POST `/api/v1/auth/session/validate`，请求体包含 `session_id`
- **THEN** router MUST 查询 Redis `auth_session:{session_id}`
- **THEN** 如果 session 存在且未过期，MUST 返回 200：`{ "valid": true, "userId": "<user_id>" }`

#### Scenario: Session 无效（已删除或过期）
- **WHEN** `session_id` 在 Redis 中不存在
- **THEN** router MUST 返回 200：`{ "valid": false }`

#### Scenario: 缺少 session_id
- **WHEN** 请求体未包含 `session_id` 字段
- **THEN** router MUST 返回 422

### Requirement: Service Token 认证
Session validate 接口 SHALL 使用 service token 进行服务间认证。

#### Scenario: 合法的 service token
- **WHEN** 请求携带 `X-Service-Token` header 且值与 Router 配置的 `service_token` 匹配
- **THEN** router MUST 允许请求通过

#### Scenario: 缺少 service token
- **WHEN** 请求未携带 `X-Service-Token` header
- **THEN** router MUST 返回 401，错误码 `MISSING_SERVICE_TOKEN`

#### Scenario: service token 不匹配
- **WHEN** `X-Service-Token` 值与配置不匹配
- **THEN** router MUST 返回 403，错误码 `INVALID_SERVICE_TOKEN`

#### Scenario: Router 配置
- **WHEN** Router 启动
- **THEN** MUST 从环境变量 `SERVICE_TOKEN` 读取 service token
- **THEN** 未配置时 session validate 接口 MUST 返回 503（服务未就绪）

### Requirement: Vault 端 Session 回调验证
Vault SHALL 支持可选的 session 回调验证，在写操作时调用 Router 确认 session 有效性。

#### Scenario: 写操作触发回调
- **WHEN** Vault 收到 POST `/ingest/audio` 或 POST `/ingest/transcription` 请求
- **AND** Vault 配置 `session_validate_enabled=true`
- **AND** JWT 中包含 `sid` claim
- **THEN** Vault MUST 向 Router 发送 POST `/api/v1/auth/session/validate`
- **THEN** 请求 MUST 携带 `X-Service-Token` header
- **THEN** 请求体 MUST 包含 `{ "session_id": "<sid from JWT>" }`

#### Scenario: Session 验证通过
- **WHEN** Router 返回 `{ "valid": true }`
- **THEN** Vault MUST 继续处理写操作

#### Scenario: Session 已失效
- **WHEN** Router 返回 `{ "valid": false }`
- **THEN** Vault MUST 拒绝写操作
- **THEN** Vault MUST 返回 401，错误码 `SESSION_REVOKED`，消息 `Session has been revoked`

#### Scenario: 回调超时或失败
- **WHEN** Router 不可达或响应超时（2 秒）
- **THEN** Vault MUST 降级为仅本地 JWT 验证（允许请求通过）
- **THEN** Vault MUST 记录 WARN 日志：`Session validate callback failed, falling back to local JWT verification`

#### Scenario: JWT 无 sid claim
- **WHEN** JWT 中不包含 `sid` claim（旧版 Router 签发的 token）
- **THEN** Vault MUST 跳过 session 回调验证
- **THEN** Vault MUST 仅使用本地 JWT 验证

#### Scenario: 读操作不触发回调
- **WHEN** Vault 收到 GET `/ingest/status/*` 或 GET `/health` 请求
- **THEN** Vault MUST NOT 触发 session 回调验证
- **THEN** Vault MUST 仅使用本地 JWT 验证

#### Scenario: 功能关闭
- **WHEN** Vault 配置 `session_validate_enabled=false`（默认值）
- **THEN** Vault MUST NOT 触发任何 session 回调验证
- **THEN** 所有请求 MUST 仅使用本地 JWT 验证

### Requirement: Vault Session Validate 配置
Vault SHALL 通过配置管理 session 回调验证行为。

#### Scenario: 配置项
- **WHEN** Vault 启动
- **THEN** MUST 从环境变量读取以下配置：
  - `HEMORY_VAULT_SESSION_VALIDATE_ENABLED`（bool，默认 `false`）
  - `HEMORY_VAULT_ROUTER_SESSION_VALIDATE_URL`（string，默认 `http://127.0.0.1:8033/api/v1/auth/session/validate`）
  - `HEMORY_VAULT_ROUTER_SERVICE_TOKEN`（string，默认空）

#### Scenario: 配置缺失
- **WHEN** `session_validate_enabled=true` 但 `router_service_token` 为空
- **THEN** Vault MUST 记录 ERROR 日志
- **THEN** Vault MUST 将 session validate 降级为关闭状态
