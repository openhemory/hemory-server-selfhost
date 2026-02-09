# spec.local.watchapp.app_auth-manager

> Watch App 认证管理器：登录、token 刷新、token 验证

## Actors

| 端 | 职责 |
|----|------|
| **watchapp** | 管理认证状态，调用后端 API 登录/刷新 |
| **router** | 验证 Apple identity token，签发/刷新 JWT |

## ADDED Requirements

### Requirement: Sign in with Apple 登录
WatchAuthManager SHALL 实现 Apple ID 登录流程，调用后端 API 获取 token。

#### Scenario: 登录成功
- **WHEN** 调用 `WatchAuthManager.signInWithApple(credential:)` 传入有效的 `ASAuthorizationAppleIDCredential`
- **THEN** Manager MUST 从 credential 提取 identity token
- **THEN** Manager MUST 发送 POST 请求到 `https://hemory.net/api/v1/auth/apple-login`（DEBUG 模式）
- **THEN** 请求体 MUST 包含 `identity_token`、可选的 `display_name` 和 `email`
- **THEN** 成功后 MUST 将 access_token 和 refresh_token 存储到 WatchKeychainService
- **THEN** MUST 将 User 对象存储到 WatchKeychainService
- **THEN** MUST 返回 User 对象

#### Scenario: 登录失败
- **WHEN** 后端返回非 2xx 响应
- **THEN** Manager MUST 抛出 `AuthError.loginFailed`
- **THEN** Manager MUST NOT 存储任何 token

#### Scenario: identity token 缺失
- **WHEN** `ASAuthorizationAppleIDCredential.identityToken` 为 nil
- **THEN** Manager MUST 抛出 `AuthError.loginFailed`

### Requirement: Token 自动刷新
WatchAuthManager SHALL 在 access token 过期时自动使用 refresh token 获取新 token。

#### Scenario: access token 过期时刷新
- **WHEN** 调用 `ensureValidToken()` 且 access token 已过期或即将过期（1 分钟内）
- **THEN** Manager MUST 从 Keychain 读取 refresh_token
- **THEN** Manager MUST 发送 POST 请求到 `https://hemory.net/api/v1/auth/refresh`
- **THEN** 请求体 MUST 包含 `refresh_token`
- **THEN** 成功后 MUST 更新 Keychain 中的 access_token 和 refresh_token
- **THEN** MUST 返回新的 access_token

#### Scenario: refresh token 也失效
- **WHEN** 刷新请求返回 HTTP 401
- **THEN** Manager MUST 清空 Keychain 中所有认证数据
- **THEN** Manager MUST 抛出 `AuthError.notAuthenticated`
- **THEN** Watch App MUST 跳转到登录页

#### Scenario: 并发刷新合并
- **WHEN** 多个 API 调用同时触发 token 刷新
- **THEN** Manager MUST 仅发起一次刷新请求
- **THEN** 所有等待方 MUST 共享同一个刷新结果

### Requirement: 认证状态查询
WatchAuthManager SHALL 提供认证状态查询接口。

#### Scenario: 已认证
- **WHEN** 调用 `isAuthenticated()`
- **THEN** 如果 Keychain 中存在 refresh_token MUST 返回 `true`

#### Scenario: 未认证
- **WHEN** 调用 `isAuthenticated()`
- **THEN** 如果 Keychain 中无 refresh_token MUST 返回 `false`

### Requirement: 登出
WatchAuthManager SHALL 提供登出功能。

#### Scenario: 正常登出
- **WHEN** 调用 `signOut()`
- **THEN** Manager MUST 尝试调用 `DELETE /api/v1/auth/logout`（best effort）
- **THEN** Manager MUST 清空 Keychain 中所有认证数据
- **THEN** Manager MUST 清空内存中的缓存 token 和用户信息

### Requirement: API 调用 401 处理
WatchAuthManager SHALL 在 API 返回 401 且 refresh 也失败时触发登出。

#### Scenario: 401 后 refresh 失败
- **WHEN** API 调用返回 401 且 refresh token 刷新也返回 401
- **THEN** Manager MUST 调用 `signOut()` 清空所有认证数据
- **THEN** Watch App MUST 跳转到登录页
