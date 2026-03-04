# spec.local.iosapp.app_auth-lifecycle (delta)

> iOS 认证生命周期扩展：双模 token 管理、用户目录隔离、双向退出同步、Watch App 协同

## MODIFIED Requirements

### Requirement: 启动时恢复会话
iOS App SHALL 在启动时从 Keychain 恢复 token 和 ConnectionMode。

#### Scenario: 冷启动恢复
- **THEN** `restoreSessionOnLaunch()` MUST：
  - 从 Keychain 恢复 access_token、refresh_token、user_data、vault_bound
  - 从 UserDefaults 恢复 ConnectionMode（默认 `.cloud`）
  - token 有效或 refresh_token 存在 → `isAuthenticated = true`
  - 无有效 token → 清空 token 但保留 `selfHostVaultURL` 和 `ConnectionMode`

### Requirement: Token 自动续期
selfhost 模式下 SHALL 向 Vault 续期，cloud 模式向 Router 续期。

#### Scenario: selfhost 模式续期
- **THEN** MUST 调用 `POST {selfHostVaultURL}/auth/refresh`
- **THEN** 成功后 MUST 同步新 token 到 Watch App

#### Scenario: 续期失败
- **WHEN** selfhost 模式 refresh 失败
- **THEN** 跳转到 selfhost 登录表单（Vault 地址自动回填）

### Requirement: HTTP 401 处理
selfhost 模式下 401 MUST 跳转到 selfhost 登录表单（而非 Apple ID 登录），保留 Vault 地址。

## ADDED Requirements

### Requirement: 用户目录隔离
登录成功后 SHALL 基于服务端返回的 userId 绑定用户数据目录。

#### Scenario: selfhost 登录绑定
- **WHEN** `signInSelfHost` 返回 `TokenResponse.userId`
- **THEN** MUST 调用 `UserDirectoryBindingService.autoBindUser(serverUserId)`
- **THEN** MUST 调用 `keychain.saveLastAppleUserId(serverUserId)`
- **THEN** MUST 调用 `FileSystemService.setupBaseDirectories()`
- **THEN** 后续所有文件操作 MUST 限定在该用户目录下

#### Scenario: Apple 登录绑定
- **WHEN** `signInWithApple` 成功（Router 返回 userId）
- **THEN** MUST 使用服务端 userId（而非 Apple credential.user）绑定目录
- **THEN** 行为与 selfhost 一致

### Requirement: 双向退出登录同步
iPhone 和 Watch 之间 SHALL 通过 WCSession 同步退出事件。

#### Scenario: iPhone 退出 → Watch 跟随
- **WHEN** `AppState.signOut()` 被调用
- **THEN** MUST 调用 `WatchConnectivityService.syncSignOutToWatch()`
- **THEN** Watch 收到 `action: "signOut"` 消息后 MUST 执行本地退出
- **THEN** Watch MUST NOT 反向通知 iPhone（避免循环）

#### Scenario: Watch 退出 → iPhone 跟随
- **WHEN** Watch `WatchAuthState.signOut()` 被调用
- **THEN** Watch MUST 通过 WCSession 发送 `action: "signOut"` 到 iPhone
- **THEN** iPhone 收到后 MUST 发送 `.watchRequestedSignOut` 通知
- **THEN** `AppState` MUST 监听该通知并执行 `signOutFromWatch()`（不反向通知 Watch）

#### Scenario: 消息传递策略
- **WHEN** Watch/iPhone 可达（`isReachable`）
- **THEN** MUST 使用 `sendMessage` 实时发送
- **WHEN** 不可达
- **THEN** MUST 使用 `transferUserInfo` 队列发送

### Requirement: Watch App Token 同步
selfhost 登录成功后 SHALL 将 token 和 vaultEndpoint 同步到 Watch。

#### Scenario: 登录同步
- **WHEN** `signInSelfHost` 成功
- **THEN** MUST 调用 `WatchConnectivityService.syncTokensToWatch(accessToken:refreshToken:userId:vaultEndpoint:bound:)`
- **THEN** Watch 收到后 MUST 通过 `WatchAuthManager.handleTokenSync()` 保存

### Requirement: Watch App 认证适配
Watch App SHALL 根据同步的 vaultEndpoint 判断连接模式。

#### Scenario: Watch apiEndpoint 路由
- **WHEN** Watch 保存了 vaultEndpoint
- **THEN** selfhost 判断：endpoint 不以 Router 域名结尾
- **THEN** selfhost 模式：API 直接使用 `{vaultEndpoint}/...`
- **THEN** cloud 模式：API 使用 `{router}/api/v1/...`

#### Scenario: Watch refresh 路径
- **THEN** selfhost: `POST {vaultEndpoint}/auth/refresh`
- **THEN** cloud: `POST {router}/api/v1/auth/refresh`

#### Scenario: Watch signOut
- **THEN** selfhost: 跳过后端登出，保留 vaultEndpoint
- **THEN** cloud: 正常调用后端登出

#### Scenario: Watch 登录 UI
- **THEN** Watch MUST 移除独立 Apple Sign-In
- **THEN** Watch MUST 显示提示"请在 iPhone 上登录"

### Requirement: Watch 录音用户隔离
Watch App 的录音 SHALL 关联 userId，按用户过滤显示和上传。

#### Scenario: Recording 模型
- **THEN** `Recording` MUST 包含 `userId: String` 字段
- **THEN** 录音创建时 MUST 写入当前 userId，未登录时为 `"unassigned"`

#### Scenario: 用户过滤
- **THEN** `rebuildRecordingGroups` MUST 只显示当前用户 + unassigned 的录音
- **THEN** `syncUploadStatus` MUST 只处理当前用户的录音

#### Scenario: 登录时迁移
- **WHEN** 用户登录（token 同步完成）
- **THEN** MUST 自动停止正在进行的录音
- **THEN** MUST 将所有 `"unassigned"` 录音迁移到当前用户

### Requirement: SettingsView 退出按钮
SettingsView SHALL 显示用户信息和退出登录按钮。

#### Scenario: 用户信息显示
- **THEN** 显示 userId 前缀（隐藏完整 ID）
- **THEN** 显示连接模式标签（selfhost / cloud）

#### Scenario: 退出登录
- **THEN** 点击退出按钮 MUST 弹出确认弹窗
- **THEN** 确认后 MUST 调用 `AppState.signOut()`（触发双向退出同步）
