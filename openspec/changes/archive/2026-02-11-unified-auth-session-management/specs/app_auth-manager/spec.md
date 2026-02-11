# spec.local.watchapp.app_auth-manager (delta)

> Watch App 登录/刷新后从响应中获取并缓存 Vault 地址

## MODIFIED Requirements

### Requirement: Sign in with Apple 登录
WatchAuthManager SHALL 实现 Apple ID 登录流程，调用后端 API 获取 token。

#### Scenario: 登录成功
- **WHEN** 调用 `WatchAuthManager.signInWithApple(credential:)` 传入有效的 `ASAuthorizationAppleIDCredential`
- **THEN** Manager MUST 从 credential 提取 identity token
- **THEN** Manager MUST 发送 POST 请求到 `https://hemory.net/api/v1/auth/apple-login`（DEBUG 模式）
- **THEN** 请求体 MUST 包含 `identity_token`、可选的 `display_name` 和 `email`
- **THEN** 成功后 MUST 将 access_token 和 refresh_token 存储到 WatchKeychainService
- **THEN** MUST 将 User 对象存储到 WatchKeychainService
- **THEN** MUST 从响应中读取 `vault_endpoint` 并存储到 WatchKeychainService
- **THEN** 如果响应中无 `vault_endpoint`（旧版 Router），MUST 使用编译时默认值 `https://hemory.net`
- **THEN** MUST 返回 User 对象

### Requirement: Token 自动刷新
WatchAuthManager SHALL 在 access token 过期时自动使用 refresh token 获取新 token。

#### Scenario: access token 过期时刷新
- **WHEN** 调用 `ensureValidToken()` 且 access token 已过期或即将过期（1 分钟内）
- **THEN** Manager MUST 从 Keychain 读取 refresh_token
- **THEN** Manager MUST 发送 POST 请求到 `https://hemory.net/api/v1/auth/refresh`
- **THEN** 请求体 MUST 包含 `refresh_token`
- **THEN** 成功后 MUST 更新 Keychain 中的 access_token 和 refresh_token
- **THEN** MUST 从响应中读取 `vault_endpoint` 并更新 WatchKeychainService 中的缓存
- **THEN** MUST 返回新的 access_token

#### Scenario: refresh token 也失效
- **WHEN** 刷新请求返回 HTTP 401
- **THEN** Manager MUST 清空 Keychain 中所有认证数据（含 vault_endpoint）
- **THEN** Manager MUST 抛出 `AuthError.notAuthenticated`
- **THEN** Watch App MUST 跳转到登录页

## ADDED Requirements

### Requirement: Vault Endpoint 管理
WatchAuthManager SHALL 管理 Vault 地址的缓存和查询。

#### Scenario: 获取 Vault 地址
- **WHEN** 调用 `getVaultEndpoint()`
- **THEN** Manager MUST 从 WatchKeychainService 读取缓存的 vault_endpoint
- **THEN** 如果缓存为空，MUST 返回编译时默认值 `https://hemory.net`

#### Scenario: 登出时清空
- **WHEN** 调用 `signOut()`
- **THEN** Manager MUST 清空 WatchKeychainService 中的 vault_endpoint
