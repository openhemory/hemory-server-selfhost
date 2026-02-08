# spec.domain.auth.session-management

> Auth Session 管理：登录会话创建、查询、销毁、与转录会话分离

## Actors

| 端 | 职责 |
|----|------|
| **router** | 创建/管理 auth session，存储在 Redis |
| **iosapp** | 查询当前 session 状态，触发登出 |

## API Contract

| 接口 | 方法 | 认证 |
|------|------|------|
| `/api/v1/auth/session` | GET | Bearer Token |
| `/api/v1/auth/logout` | DELETE | Bearer Token |

## ADDED Requirements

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

### Requirement: Auth Session 查询
Router SHALL 提供查询当前 auth session 的接口。

#### Scenario: 查询当前 session
- **WHEN** 客户端发送 GET /api/v1/auth/session（携带有效 access token）
- **THEN** router MUST 返回当前用户的 session 信息
- **THEN** 响应 MUST 包含 user_id、created_at、last_active_at

#### Scenario: access token 无效时查询
- **WHEN** 客户端发送 GET /api/v1/auth/session（access token 无效）
- **THEN** router MUST 返回 401，错误码 `INVALID_TOKEN`

#### Scenario: access token 过期时查询
- **WHEN** 客户端发送 GET /api/v1/auth/session（access token 已过期）
- **THEN** router MUST 返回 401，错误码 `TOKEN_EXPIRED`

### Requirement: Auth Session 与 Transcription Session 分离
系统 SHALL 明确区分 auth session（登录会话）和 transcription session（转录会话）。

#### Scenario: 概念分离
- **WHEN** 系统中使用 "session" 概念
- **THEN** auth session MUST 使用 `auth_session:` 前缀存储在 Redis
- **THEN** transcription session MUST 继续使用 `session:` 前缀存储在 Redis
- **THEN** 两者 MUST NOT 共享数据结构

#### Scenario: 关系约束
- **WHEN** 用户创建 transcription session
- **THEN** MUST 先有有效的 auth session（通过 access token 验证）
- **THEN** 一个 auth session 下可以有多个 transcription session

### Requirement: 登出
Router SHALL 提供登出接口，销毁 auth session 和关联的 refresh token。

#### Scenario: 正常登出
- **WHEN** 客户端发送 DELETE /api/v1/auth/logout（携带有效 access token）
- **THEN** router MUST 删除该用户当前的 auth session
- **THEN** router MUST 删除关联的 refresh token 记录
- **THEN** router MUST 返回 204 No Content
- **THEN** access token 在过期前仍然有效（无黑名单机制）

#### Scenario: 已登出后再次登出
- **WHEN** 客户端发送 DELETE /api/v1/auth/logout 但 session 已不存在
- **THEN** router MUST 返回 204 No Content（幂等操作）

### Requirement: Session 过期
Auth session SHALL 在 refresh token 过期时自动失效。

#### Scenario: session 自然过期
- **WHEN** auth session 的 Redis TTL 到期（30 天）
- **THEN** session 记录 MUST 被 Redis 自动删除
- **THEN** 关联的 refresh token 也 MUST 已过期（TTL 一致）

#### Scenario: refresh token 刷新时延长 session
- **WHEN** 用户成功刷新 token
- **THEN** router MUST 更新 auth session 的 last_active_at
- **THEN** router MUST 重置 auth session 的 TTL 为 30 天
