# spec.domain.sync.watch-phone-transfer (delta)

> Watch ↔ iPhone 文件传输 — 新增 auth token 同步消息

## ADDED Requirements

### Requirement: Auth Token 同步消息协议
WatchConnectivity SHALL 支持 auth token 从 iPhone 同步到 Watch 的消息协议。

#### Scenario: syncAuthTokens 消息定义
- **WHEN** iPhone 需要同步 token 到 Watch
- **THEN** 消息 MUST 使用 action = `"syncAuthTokens"`
- **THEN** 消息 MUST 包含以下字段：

| 字段 | 类型 | 必填 | 说明 |
|------|------|------|------|
| action | String | 是 | 固定值 `"syncAuthTokens"` |
| accessToken | String | 是 | JWT access token |
| refreshToken | String | 是 | Opaque refresh token |
| timestamp | Double | 是 | Unix 时间戳 |

#### Scenario: 消息优先级
- **WHEN** iPhone 发送 syncAuthTokens 消息
- **THEN** MUST 优先使用 `sendMessage`（实时投递）
- **THEN** 如果 Watch 不可达 MUST fallback 到 `transferUserInfo`（最终一致性投递）

#### Scenario: 与现有消息协议兼容
- **WHEN** Watch 收到 WCSession 消息
- **THEN** `handleIncomingMessage` MUST 根据 `action` 字段路由到对应处理器
- **THEN** `syncAuthTokens` action MUST 与现有 `syncAck`、`syncComplete`、`requestFileList` 等 action 共存
- **THEN** 未知 action MUST 返回 `{ "status": "unknown action" }`

### Requirement: Token 同步触发时机
iPhone SHALL 在特定时机触发 token 同步到 Watch。

#### Scenario: 登录成功后同步
- **WHEN** iOS App 用户通过 Sign in with Apple 登录成功
- **THEN** iOS App MUST 在获得 token 后立即触发 syncAuthTokens 消息
- **THEN** 同步 MUST 在 `AuthManager.signInWithApple()` 返回前完成发送（不阻塞等待 Watch 确认）

#### Scenario: Watch 未配对时跳过
- **WHEN** iOS App 登录成功但 `WCSession.isPaired == false` 或 `WCSession.isWatchAppInstalled == false`
- **THEN** iOS App MUST 静默跳过 token 同步
- **THEN** MUST NOT 影响 iOS App 的登录流程
