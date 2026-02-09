# spec.domain.auth.identity-session (delta)

> 身份认证与会话管理 — BREAKING: iOS 端移除自动刷新，启动清空 token；新增 Watch 端支持

## MODIFIED Requirements

### Requirement: iOS 端 Token 管理
iOS App SHALL 使用 Keychain 安全存储 Token。**不再实现自动刷新，启动时清空 token。**

#### Scenario: Token 存储
- **WHEN** 登录成功获得 token
- **THEN** iOS app MUST 将 access_token 存储到 Keychain
- **THEN** iOS app MAY 忽略 refresh_token（不存储）
- **THEN** MUST NOT 使用 UserDefaults 存储 token

#### Scenario: 启动时清空 Token
- **WHEN** iOS app 启动（`AppDelegate.didFinishLaunchingWithOptions`）
- **THEN** iOS app MUST 清空 Keychain 中的 access_token、refresh_token、user_data
- **THEN** iOS app MUST 显示登录页，强制用户通过 Apple ID 重新验证

#### Scenario: Token 失效立即登出
- **WHEN** 任何 API 调用返回 HTTP 401
- **THEN** iOS app MUST 立即清空 Keychain 中所有认证数据
- **THEN** iOS app MUST 跳转到登录页
- **THEN** iOS app MUST NOT 尝试使用 refresh token 自动刷新

## REMOVED Requirements

### Requirement: iOS 端 Token 自动刷新
**Reason**: 安全加固 — 移除自动刷新机制，每次启动强制 Apple ID 验证，token 失效立即登出。
**Migration**: iOS App 不再调用 `/api/v1/auth/refresh`。用户需在每次启动时通过 Sign in with Apple 重新登录。Watch App 保留 refresh 能力。

## ADDED Requirements

### Requirement: Watch 端 Token 管理
Watch App SHALL 使用 Keychain 安全存储 Token，并实现自动刷新。

#### Scenario: Token 存储
- **WHEN** Watch App 登录成功或从 iPhone 同步获得 token
- **THEN** Watch App MUST 将 access_token 和 refresh_token 存储到 Keychain
- **THEN** MUST NOT 使用 UserDefaults 存储 token

#### Scenario: Token 自动刷新
- **WHEN** Watch App 的 access token 距离过期还有 1 分钟
- **THEN** Watch App MUST 主动调用 `/api/v1/auth/refresh` 刷新接口
- **THEN** 刷新成功后 MUST 更新 Keychain 中的 access_token 和 refresh_token

#### Scenario: Watch 登录状态恢复
- **WHEN** Watch App 启动
- **THEN** MUST 从 Keychain 读取 token
- **THEN** 如果 access token 有效则直接进入主界面
- **THEN** 如果 access token 过期但 refresh token 有效则自动刷新
- **THEN** 如果 refresh token 也过期则跳转登录页

### Requirement: 多端认证支持
系统 SHALL 支持 iOS App 和 Watch App 同时认证。

#### Scenario: 两端独立 session
- **WHEN** 用户在 iOS App 和 Watch App 分别登录
- **THEN** router MUST 为每个设备创建独立的 auth session
- **THEN** 一个设备登出 MUST NOT 影响另一个设备的 session

#### Scenario: Watch 使用 iPhone 同步的 token
- **WHEN** Watch App 收到 iPhone 同步的 token
- **THEN** Watch App MUST 使用该 token 调用后端 API
- **THEN** token 的 session 与 iPhone 端共享（同一个 refresh token）
