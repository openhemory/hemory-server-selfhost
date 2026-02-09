# spec.domain.sync.watch-token-sync

> WatchConnectivity Token 同步：iPhone 登录后将 token 推送到 Watch

## Actors

| 端 | 职责 |
|----|------|
| **iosapp** | 登录成功后通过 WCSession 推送 token 到 Watch |
| **watchapp** | 接收 token 并存储到 Keychain |

## API Contract

| 协议 | 方向 | 消息类型 |
|------|------|----------|
| WatchConnectivity `sendMessage` | iPhone → Watch | `syncAuthTokens` |
| WatchConnectivity `transferUserInfo` | iPhone → Watch | `syncAuthTokens`（fallback） |

## ADDED Requirements

### Requirement: iPhone 推送 Token 到 Watch
iOS App SHALL 在用户登录成功后将 token 推送到 Watch。

#### Scenario: 登录成功后推送
- **WHEN** iOS App 用户通过 Sign in with Apple 登录成功
- **THEN** App MUST 调用 `WatchConnectivityService.syncTokensToWatch(accessToken:refreshToken:)`
- **THEN** 推送 MUST 在登录成功后立即执行（不延迟）

#### Scenario: Watch 可达时使用 sendMessage
- **WHEN** `WCSession.isReachable == true`
- **THEN** App MUST 使用 `session.sendMessage()` 发送 token
- **THEN** 消息格式 MUST 为：`{ "action": "syncAuthTokens", "accessToken": "<jwt>", "refreshToken": "<opaque>", "timestamp": <unix_timestamp> }`

#### Scenario: Watch 不可达时使用 transferUserInfo
- **WHEN** `WCSession.isReachable == false` 或 `sendMessage` 失败
- **THEN** App MUST 使用 `session.transferUserInfo()` 作为 fallback
- **THEN** 消息格式 MUST 与 sendMessage 相同
- **THEN** token 将在 Watch 下次可达时自动投递

#### Scenario: WCSession 未激活
- **WHEN** `WCSession.activationState != .activated` 或 Watch 未配对
- **THEN** App MUST 静默跳过 token 推送（不报错）
- **THEN** App MUST 记录 INFO 日志："Watch not available, skipping token sync"

### Requirement: Watch 接收 Token
Watch App SHALL 接收 iPhone 推送的 token 并存储到 Keychain。

#### Scenario: 通过 sendMessage 接收
- **WHEN** Watch 收到 `action: "syncAuthTokens"` 消息（via `session(_:didReceiveMessage:)`）
- **THEN** Watch MUST 提取 `accessToken` 和 `refreshToken` 字段
- **THEN** Watch MUST 将 token 存储到 WatchKeychainService
- **THEN** Watch MUST 更新 `WatchAuthManager` 的认证状态
- **THEN** 如果 Watch 当前在登录页 MUST 自动跳转到主界面

#### Scenario: 通过 transferUserInfo 接收
- **WHEN** Watch 收到 `action: "syncAuthTokens"` 消息（via `session(_:didReceiveUserInfo:)`）
- **THEN** Watch MUST 执行与 sendMessage 接收相同的处理逻辑

#### Scenario: 消息格式无效
- **WHEN** Watch 收到 `syncAuthTokens` 消息但缺少 `accessToken` 或 `refreshToken` 字段
- **THEN** Watch MUST 忽略该消息
- **THEN** Watch MUST 记录 WARN 日志："Invalid syncAuthTokens message: missing fields"

### Requirement: Token 同步安全性
Token 同步 SHALL 确保传输安全。

#### Scenario: 传输加密
- **WHEN** token 通过 WatchConnectivity 传输
- **THEN** 传输 MUST 依赖 WatchConnectivity 框架内置的加密机制（Apple 保证端到端加密）
- **THEN** App MUST NOT 在日志中打印完整 token 内容

#### Scenario: 旧 token 覆盖
- **WHEN** Watch 已有存储的 token 且收到新的 syncAuthTokens 消息
- **THEN** Watch MUST 用新 token 覆盖旧 token
- **THEN** Watch MUST 更新内存中的缓存 token
