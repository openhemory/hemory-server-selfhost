# spec.domain.auth.session-management (delta)

> Auth Session 管理 — 扩展支持 Watch App 设备

## MODIFIED Requirements

### Requirement: Auth Session 创建
Router SHALL 在用户登录成功时创建 auth session，代表一次登录状态。

#### Scenario: 登录时创建 session
- **WHEN** 用户通过 Apple ID 登录成功
- **THEN** router MUST 创建 auth session，生成唯一 session_id（UUID v4）
- **THEN** session MUST 存储在 Redis：`auth_session:{session_id}`
- **THEN** session MUST 包含 user_id、device_info、created_at、last_active_at
- **THEN** session TTL MUST 为 30 天（与 refresh token 生命周期一致）

#### Scenario: session 与 refresh token 绑定
- **WHEN** 创建 auth session
- **THEN** session_id MUST 记录在 refresh token 的 Redis 记录中
- **THEN** 一个 refresh token 对应一个 auth session

#### Scenario: Watch App 登录创建 session
- **WHEN** Watch App 用户通过 Apple ID 登录成功
- **THEN** router MUST 创建独立的 auth session
- **THEN** session 的 device_info MUST 标识为 watchOS 设备
- **THEN** session MUST 与 iOS App 的 session 独立（不同 session_id）

## ADDED Requirements

### Requirement: 多设备 Session 管理
Router SHALL 支持同一用户在多个设备上同时拥有 auth session。

#### Scenario: 同一用户多设备 session
- **WHEN** 同一用户在 iOS App 和 Watch App 分别登录
- **THEN** router MUST 为每个设备创建独立的 auth session
- **THEN** 每个 session MUST 有独立的 refresh token
- **THEN** `user_sessions:{user_id}` 集合 MUST 包含所有设备的 session_id

#### Scenario: 单设备登出不影响其他设备
- **WHEN** 用户在 iOS App 登出
- **THEN** router MUST 仅删除 iOS App 对应的 auth session
- **THEN** Watch App 的 auth session MUST 保持有效
- **THEN** Watch App 的 refresh token MUST 保持有效

#### Scenario: 查询 session 返回当前设备
- **WHEN** 客户端发送 GET /api/v1/auth/session
- **THEN** router MUST 返回与当前 access token 关联的 session 信息
- **THEN** 如果用户有多个 session，MUST 返回当前 token 对应的那个
