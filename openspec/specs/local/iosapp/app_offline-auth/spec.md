# spec.local.iosapp.app_offline-auth

> iOS App 离线认证：网络不可用或 router 不可用时使用 Face ID/Touch ID 本地验证，允许浏览离线数据

## Actors

| 端 | 职责 |
|----|------|
| **iosapp** | 检测网络状态，触发生物识别验证，管理离线模式 |

## Requirements

### Requirement: 网络状态检测
iOS App SHALL 在登录页检测网络可用性，决定是否显示离线模式入口。

#### Scenario: 网络不可用时显示离线入口
- **WHEN** `AuthView` 显示时且 `NWPathMonitor` 检测到网络不可用（`path.status != .satisfied`）
- **WHEN** Keychain 中存在 `last_apple_user_id`（用户曾经成功登录过）
- **THEN** App MUST 在 Sign in with Apple 按钮下方显示 "离线模式" 按钮
- **THEN** "离线模式" 按钮 MUST 包含说明文字："使用 Face ID 浏览离线数据"

#### Scenario: 网络不可用且从未登录过
- **WHEN** `AuthView` 显示时且 `NWPathMonitor` 检测到网络不可用
- **WHEN** Keychain 中不存在 `last_apple_user_id`
- **THEN** App MUST NOT 显示 "离线模式" 按钮
- **THEN** App MUST 显示提示文字："网络不可用，请连接网络后登录"

#### Scenario: 网络可用时隐藏离线入口
- **WHEN** `AuthView` 显示时且 `NWPathMonitor` 检测到网络可用（`path.status == .satisfied`）
- **THEN** App MUST NOT 显示 "离线模式" 按钮
- **THEN** App MUST 仅显示 Sign in with Apple 按钮

#### Scenario: 网络状态变化时动态更新
- **WHEN** 用户在 `AuthView` 页面且网络状态发生变化
- **THEN** App MUST 动态显示或隐藏 "离线模式" 按钮
- **THEN** 状态切换 MUST 在 1 秒内反映到 UI

### Requirement: 生物识别验证
iOS App SHALL 使用 LocalAuthentication 框架进行离线身份验证。

#### Scenario: Face ID/Touch ID 验证成功（网络不可用场景）
- **WHEN** 用户在网络不可用时点击 "离线模式" 按钮
- **THEN** App MUST 调用 `LAContext.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "验证身份以浏览离线数据")`
- **THEN** 验证成功后 MUST 从 Keychain 读取 `last_apple_user_id` 确定用户身份
- **THEN** `AppState.isAuthenticated` MUST 设为 `true`
- **THEN** `AppState.isOfflineMode` MUST 设为 `true`
- **THEN** `AppState.currentUser` MUST 设为基于 `last_apple_user_id` 构建的 User 对象
- **THEN** App MUST 加载该用户的本地数据目录
- **THEN** App MUST 跳转到主界面

#### Scenario: Face ID/Touch ID 验证成功（router 不可用场景）
- **WHEN** 用户完成 Apple Sign In 但 router 调用失败，选择离线模式后触发 Face ID 验证
- **THEN** App MUST 调用 `LAContext.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "验证身份以浏览离线数据")`
- **THEN** 验证成功后 MUST 使用刚获取的 `credential.user` 作为 Apple User ID
- **THEN** MUST 将 `credential.user` 保存到 Keychain `last_apple_user_id`
- **THEN** `AppState.isAuthenticated` MUST 设为 `true`
- **THEN** `AppState.isOfflineMode` MUST 设为 `true`
- **THEN** `AppState.currentUser` MUST 设为基于 credential 构建的 User 对象
- **THEN** App MUST 加载该用户的本地数据目录
- **THEN** App MUST 跳转到主界面

#### Scenario: Face ID/Touch ID 验证失败
- **WHEN** 用户点击 "离线模式" 按钮但生物识别验证失败（用户取消或验证不通过）
- **THEN** App MUST 保持在 `AuthView` 登录页
- **THEN** App MUST 显示错误提示 "验证失败"
- **THEN** `AppState.isAuthenticated` MUST 保持 `false`

#### Scenario: 设备不支持生物识别
- **WHEN** 设备不支持 Face ID/Touch ID（`LAContext.canEvaluatePolicy` 返回 `false`）
- **THEN** App MUST NOT 显示 "离线模式" 按钮（无论网络状态）
- **THEN** 用户 MUST 等待网络恢复后通过 Apple ID 登录

### Requirement: 离线模式功能限制
iOS App SHALL 在离线模式下限制功能，仅允许浏览本地数据。离线模式下 SHALL 跳过所有需要有效 token 的服务调用。

#### Scenario: 离线模式可用功能
- **WHEN** `AppState.isOfflineMode == true`
- **THEN** App MUST 允许浏览本地录音列表
- **THEN** App MUST 允许播放本地录音文件
- **THEN** App MUST 允许查看已缓存的转录文本
- **THEN** App MUST 允许查看已缓存的对话摘要

#### Scenario: 离线模式禁用功能
- **WHEN** `AppState.isOfflineMode == true`
- **THEN** App MUST 禁用录音上传功能
- **THEN** App MUST 禁用转录请求功能
- **THEN** App MUST 禁用 Agent 对话功能
- **THEN** App MUST 禁用声纹识别功能
- **THEN** App MUST 禁用 Watch 同步功能

#### Scenario: 离线模式下跳过 Vault 同步
- **WHEN** `AppState.isOfflineMode == true`
- **WHEN** 主界面加载时（`MainView.onAppear`）
- **THEN** App MUST 跳过 `UserConfigService.syncFromVault()` 调用
- **THEN** App MUST NOT 调用任何需要有效 token 的网络请求
- **THEN** 各服务调用 `ensureValidToken()` 失败时 MUST 静默降级，MUST NOT 触发登出

#### Scenario: 离线模式 UI 标识
- **WHEN** `AppState.isOfflineMode == true`
- **THEN** App MUST 在主界面顶部显示 "离线模式" 标识（badge）
- **THEN** 被禁用的功能按钮 MUST 显示为灰色不可点击状态
- **THEN** 点击被禁用的功能 MUST 显示提示 "此功能需要网络连接，请登录后使用"

### Requirement: 离线模式退出
iOS App SHALL 在网络恢复或用户主动操作时退出离线模式。

#### Scenario: 用户主动退出离线模式
- **WHEN** 用户在离线模式下点击 "离线模式" 标识或设置中的 "退出离线模式"
- **THEN** App MUST 设置 `AppState.isAuthenticated = false`、`AppState.isOfflineMode = false`
- **THEN** App MUST 跳转到 `AuthView` 登录页

#### Scenario: 网络恢复时提示
- **WHEN** 用户在离线模式下且 `NWPathMonitor` 检测到网络恢复
- **THEN** App MUST 显示提示 "网络已恢复，是否登录以使用完整功能？"
- **THEN** 用户选择 "登录" 时 MUST 退出离线模式并跳转到 `AuthView`
- **THEN** 用户选择 "稍后" 时 MUST 保持离线模式
