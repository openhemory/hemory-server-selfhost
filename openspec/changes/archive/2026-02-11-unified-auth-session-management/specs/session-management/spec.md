# spec.domain.auth.session-management (delta)

> Session 记录中新增 `vault_endpoint` 字段，支持按用户路由到不同 Vault 实例

## MODIFIED Requirements

### Requirement: Auth Session 创建
Router SHALL 在用户登录成功时创建 auth session，代表一次登录状态。

#### Scenario: 登录时创建 session
- **WHEN** 用户通过 Apple ID 登录成功
- **THEN** router MUST 创建 auth session，生成唯一 session_id（UUID v4）
- **THEN** session MUST 存储在 Redis：`auth_session:{session_id}`
- **THEN** session MUST 包含 user_id、device_info、created_at、last_active_at、vault_endpoint
- **THEN** session TTL MUST 为 30 天（与 refresh token 生命周期一致）
- **THEN** `vault_endpoint` MUST 为 Router 配置的 default_vault_url

#### Scenario: session 与 refresh token 绑定
- **WHEN** 创建 auth session
- **THEN** session_id MUST 记录在 refresh token 的 Redis 记录中
- **THEN** 一个 refresh token 对应一个 auth session

#### Scenario: Watch App 登录创建 session
- **WHEN** Watch App 用户通过 Apple ID 登录成功
- **THEN** router MUST 创建独立的 auth session
- **THEN** session 的 device_info MUST 标识为 watchOS 设备
- **THEN** session MUST 与 iOS App 的 session 独立（不同 session_id）
- **THEN** session 的 vault_endpoint MUST 与 iOS App session 相同（同一用户）
