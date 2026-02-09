# spec.local.iosapp.app_auth-lifecycle

> iOS App 认证生命周期管理：启动清空 token、强制 Apple ID 登录、token 失效立即登出、无自动刷新

## Actors

| 端 | 职责 |
|----|------|
| **iosapp** | 管理认证生命周期，清空 token，触发登录/登出 |
| **router** | 验证 Apple identity token，签发 JWT |

## ADDED Requirements

### Requirement: 启动时清空 Token
iOS App SHALL 在每次启动时清空 Keychain 中的所有认证 token，强制用户重新验证身份。

#### Scenario: App 冷启动清空 token
- **WHEN** iOS App 执行 `AppDelegate.didFinishLaunchingWithOptions`
- **THEN** App MUST 调用 `KeychainService.shared.clearAllAuthData()` 清空 access_token、refresh_token、user_data
- **THEN** `AppState.isAuthenticated` MUST 为 `false`
- **THEN** App MUST 显示 `AuthView` 登录页

#### Scenario: App 从后台恢复不清空 token
- **WHEN** iOS App 从后台恢复到前台（`scenePhase` 从 `.background` 变为 `.active`）
- **THEN** App MUST NOT 清空 token
- **THEN** 如果 token 仍然有效，用户 MUST 保持在主界面

### Requirement: 强制 Apple ID 登录
iOS App SHALL 在每次启动后要求用户通过 Sign in with Apple 重新验证身份。

#### Scenario: 正常登录流程
- **WHEN** 用户在 `AuthView` 点击 Sign in with Apple 按钮
- **THEN** App MUST 调用 `ASAuthorizationController` 获取 Apple identity token
- **THEN** App MUST 发送 identity token 到 `POST /api/v1/auth/apple-login`
- **THEN** 登录成功后 App MUST 将 access_token 存储到 Keychain
- **THEN** `AppState.isAuthenticated` MUST 设为 `true`
- **THEN** App MUST 跳转到主界面

#### Scenario: 登录失败
- **WHEN** 用户点击 Sign in with Apple 但后端返回错误
- **THEN** App MUST 显示错误提示 "登录失败，请重试"
- **THEN** App MUST 保持在 `AuthView` 登录页
- **THEN** App MUST NOT 存储任何 token

### Requirement: Token 失效立即登出
iOS App SHALL 在 API 调用返回 401 时立即清空 token 并跳转到登录页。

#### Scenario: API 返回 401 触发登出
- **WHEN** 任何 API 调用返回 HTTP 401
- **THEN** App MUST 立即调用 `AuthManager.signOut()` 清空所有 token
- **THEN** `AppState.isAuthenticated` MUST 设为 `false`
- **THEN** App MUST 跳转到 `AuthView` 登录页
- **THEN** App MUST NOT 尝试自动刷新 token

#### Scenario: 非 401 错误不触发登出
- **WHEN** API 调用返回 HTTP 500、503 或网络超时
- **THEN** App MUST NOT 清空 token
- **THEN** App MUST NOT 跳转到登录页
- **THEN** App MUST 显示适当的错误提示

### Requirement: 移除自动刷新逻辑
iOS App SHALL 移除所有 token 自动刷新机制。

#### Scenario: 移除 refresh token 刷新
- **WHEN** access token 过期
- **THEN** App MUST NOT 调用 `/api/v1/auth/refresh` 端点
- **THEN** App MUST NOT 使用 refresh token 获取新的 access token
- **THEN** App MUST 在下次 API 调用时收到 401 并触发登出

#### Scenario: 移除预刷新逻辑
- **WHEN** access token 距离过期还有 1 分钟
- **THEN** App MUST NOT 主动发起 token 刷新请求
- **THEN** App MUST 继续使用当前 token 直到过期

### Requirement: Token 存储简化
iOS App SHALL 仅存储 access_token，不再需要 refresh_token。

#### Scenario: 登录成功后存储
- **WHEN** 登录成功获得 TokenResponse
- **THEN** App MUST 将 access_token 存储到 Keychain
- **THEN** App MAY 忽略 refresh_token（不存储）
- **THEN** App MUST 将 user 信息存储到 Keychain

#### Scenario: 登出时清空
- **WHEN** 触发登出（手动或 401）
- **THEN** App MUST 清空 Keychain 中的 access_token 和 user_data
