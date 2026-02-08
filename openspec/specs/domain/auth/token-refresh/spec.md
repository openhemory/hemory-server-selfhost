# spec.domain.auth.token-refresh

> Token 刷新：access token 自动续期、refresh token rotation、安全防护

## Actors

| 端 | 职责 |
|----|------|
| **iosapp** | 检测 access token 过期，调用刷新接口 |
| **router** | 验证 refresh token，签发新 token，实施 rotation |

## API Contract

| 接口 | 方法 | 认证 |
|------|------|------|
| `/api/v1/auth/refresh` | POST | 无（通过 refresh token 认证） |

## ADDED Requirements

### Requirement: Refresh Token 验证
Router SHALL 验证客户端提交的 refresh token 的有效性。

#### Scenario: 验证合法的 refresh token
- **WHEN** 客户端提交有效的 refresh token
- **THEN** router MUST 计算 token 的 SHA-256 hash
- **THEN** router MUST 从 Redis 查询 `refresh_token:{hash}`
- **THEN** 记录存在且未过期时验证通过

#### Scenario: refresh token 不存在
- **WHEN** 客户端提交的 refresh token 在 Redis 中不存在
- **THEN** router MUST 返回 401，错误码 `INVALID_REFRESH_TOKEN`

#### Scenario: refresh token 已过期
- **WHEN** refresh token 的 Redis TTL 已到期
- **THEN** router MUST 返回 401，错误码 `REFRESH_TOKEN_EXPIRED`
- **THEN** 客户端 MUST 跳转到登录页

### Requirement: 新 Token 签发
Router SHALL 在 refresh token 验证通过后签发新的 access token 和 refresh token。

#### Scenario: 刷新成功
- **WHEN** refresh token 验证通过
- **THEN** router MUST 签发新的 JWT access token（15 分钟有效期）
- **THEN** router MUST 签发新的 opaque refresh token（30 天有效期）
- **THEN** router MUST 返回 access_token、refresh_token、token_type、expires_in

#### Scenario: 新 access token 内容
- **WHEN** 签发新 access token
- **THEN** token MUST 包含与原 token 相同的 user_id（sub）
- **THEN** token MUST 有新的 jti（唯一标识符）
- **THEN** token MUST 有新的 iat 和 exp

### Requirement: Refresh Token Rotation
Router SHALL 实施 refresh token rotation 机制，每次刷新后旧 token 失效。

#### Scenario: 旧 refresh token 失效
- **WHEN** 签发新 refresh token 成功
- **THEN** router MUST 将旧 refresh token 标记为 "已使用"（设置 `used:true` 字段）
- **THEN** 标记后的旧 token 记录 MUST 保留 1 小时（用于重用检测），之后由 Redis TTL 自动删除
- **THEN** 旧 refresh token MUST NOT 能再次用于刷新（提交已标记 token 视为重用攻击）

#### Scenario: 新 refresh token 存储
- **WHEN** 签发新 refresh token
- **THEN** router MUST 将新 token 的 SHA-256 hash 存入 Redis
- **THEN** Redis 记录 MUST 包含 user_id、session_id、created_at、expires_at
- **THEN** TTL MUST 为 30 天

### Requirement: Refresh Token 重用检测
Router SHALL 检测 refresh token 重用攻击，撤销可疑用户的所有 token。

#### Scenario: 检测到旧 token 重用
- **WHEN** 客户端提交的 refresh token 已被标记为 "已使用"
- **THEN** router MUST 识别为潜在的 token 盗用
- **THEN** router MUST 撤销该用户的所有 refresh token
- **THEN** router MUST 删除该用户的所有 auth session
- **THEN** router MUST 返回 401，错误码 `TOKEN_REUSE_DETECTED`
- **THEN** router MUST 记录 WARN 日志，包含 user_id 和时间戳

#### Scenario: 标记已使用的 token
- **WHEN** refresh token 被成功使用一次
- **THEN** router MUST 在 Redis 中标记该 token 为 "已使用"（设置 `used:true` 字段）
- **THEN** 标记记录 MUST 保留 1 小时（用于检测重用）

### Requirement: iOS 端刷新策略
iOS App SHALL 实施主动刷新和被动刷新相结合的策略。

#### Scenario: 主动刷新（过期前）
- **WHEN** access token 距离过期还有 1 分钟
- **THEN** iOS app MUST 主动调用 /api/v1/auth/refresh
- **THEN** 刷新成功后 MUST 更新 Keychain 中的 token
- **THEN** 刷新失败时 MUST 记录错误但不阻塞用户操作

#### Scenario: 被动刷新（收到 401）
- **WHEN** API 请求返回 401 且错误码为 `TOKEN_EXPIRED`
- **THEN** iOS app MUST 调用 /api/v1/auth/refresh
- **THEN** 刷新成功后 MUST 重试原始请求
- **THEN** 刷新失败时 MUST 跳转到登录页

#### Scenario: refresh token 过期
- **WHEN** 调用 /api/v1/auth/refresh 返回 401 且错误码为 `REFRESH_TOKEN_EXPIRED`
- **THEN** iOS app MUST 清除 Keychain 中的所有 token
- **THEN** iOS app MUST 跳转到登录页

### Requirement: Auth Session 更新
Router SHALL 在 token 刷新时更新关联的 auth session。

#### Scenario: 更新 session 活跃时间
- **WHEN** refresh token 刷新成功
- **THEN** router MUST 更新 auth session 的 last_active_at 为当前时间戳
- **THEN** router MUST 重置 auth session 的 Redis TTL 为 30 天

#### Scenario: session 不存在时刷新
- **WHEN** refresh token 有效但关联的 auth session 已被删除
- **THEN** router MUST 返回 401，错误码 `SESSION_NOT_FOUND`
- **THEN** router MUST 删除该 refresh token
