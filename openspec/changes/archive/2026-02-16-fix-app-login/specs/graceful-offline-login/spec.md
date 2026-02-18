# spec.local.iosapp.app_graceful-offline-login

> iOS App 在 router 不可用时的优雅降级登录流程

## Actors

| 端 | 职责 |
|----|------|
| **iosapp** | 检测 router 可达性，Apple Sign In 后降级到离线模式 |

## ADDED Requirements

### Requirement: Router 调用失败时提示离线模式
iOS App SHALL 在 Apple Sign In 成功但 router 调用失败时，提示用户可以通过生物识别进入离线模式。

#### Scenario: Router 不可用时显示离线模式提示
- **WHEN** 用户完成 Sign in with Apple 且获得 Apple identity token
- **WHEN** 调用 `POST /api/v1/auth/apple-login` 失败（网络错误、超时、HTTP 5xx）
- **THEN** App MUST 显示 Alert："服务器暂时不可用，是否以离线模式浏览本地数据？"
- **THEN** Alert MUST 包含两个按钮："离线模式" 和 "重试"

#### Scenario: 用户选择离线模式
- **WHEN** 用户在 router 失败提示中点击 "离线模式"
- **THEN** App MUST 调用 LocalAuthentication 进行 Face ID/Touch ID 验证
- **THEN** 验证成功后 MUST 设置 `AppState.isOfflineMode = true`
- **THEN** MUST 设置 `AppState.currentUser` 为从 Apple credential 获取的用户信息
- **THEN** MUST 跳转到主界面

#### Scenario: 用户选择重试
- **WHEN** 用户在 router 失败提示中点击 "重试"
- **THEN** App MUST 重新调用 `POST /api/v1/auth/apple-login`
- **THEN** 如果仍然失败 MUST 再次显示离线模式提示

#### Scenario: Router 调用超时设置
- **WHEN** 调用 `POST /api/v1/auth/apple-login`
- **THEN** URLRequest MUST 设置 `timeoutInterval` 为 10 秒
- **THEN** 超时后 MUST 视为 router 不可用，触发离线模式提示

### Requirement: 持久化 Apple User ID
iOS App SHALL 在 Keychain 中持久化 Apple User ID，用于离线模式下的用户身份识别。

#### Scenario: 登录成功后保存 Apple User ID
- **WHEN** Apple Sign In 成功获得 `ASAuthorizationAppleIDCredential`
- **THEN** App MUST 将 `credential.user`（Apple User ID）保存到 Keychain，key 为 `last_apple_user_id`
- **THEN** 此字段 MUST NOT 在 `clearTokensOnLaunch()` 时被清空

#### Scenario: 启动时读取 Apple User ID
- **WHEN** App 启动且 Keychain 中存在 `last_apple_user_id`
- **THEN** App MUST 读取该值用于确定当前用户的数据目录
- **THEN** 如果网络不可用且用户选择离线模式，MUST 使用该值加载对应用户数据

#### Scenario: 切换用户时更新 Apple User ID
- **WHEN** 用户登出后重新 Sign in with Apple，且新的 `credential.user` 与 Keychain 中的 `last_apple_user_id` 不同
- **THEN** App MUST 更新 Keychain 中的 `last_apple_user_id` 为新值
- **THEN** App MUST 切换到新用户的数据目录

### Requirement: 离线模式下的用户身份显示
iOS App SHALL 在离线模式下显示当前用户的身份信息。

#### Scenario: 离线模式显示用户名
- **WHEN** `AppState.isOfflineMode == true` 且 `AppState.currentUser` 不为空
- **THEN** 主界面顶部 MUST 显示 "离线模式 - <用户名>"
- **THEN** 如果用户名不可用，MUST 显示 "离线模式 - <Apple User ID 前 8 位>"

#### Scenario: 离线模式下的功能限制提示
- **WHEN** 用户在离线模式下点击需要网络的功能（录音上传、转录、Agent 对话等）
- **THEN** App MUST 显示提示："此功能需要网络连接，请退出离线模式并重新登录"
- **THEN** 提示 MUST 包含 "退出离线模式" 按钮

### Requirement: 网络恢复后的提示优化
iOS App SHALL 在离线模式下检测到网络恢复时，提示用户可以重新登录。

#### Scenario: 网络恢复时显示登录提示
- **WHEN** `AppState.isOfflineMode == true` 且 `NWPathMonitor` 检测到网络从不可用变为可用
- **THEN** App MUST 显示 Alert："网络已恢复，是否重新登录以使用完整功能？"
- **THEN** Alert MUST 包含 "登录" 和 "继续离线" 两个按钮

#### Scenario: 用户选择重新登录
- **WHEN** 用户在网络恢复提示中点击 "登录"
- **THEN** App MUST 调用 `AppState.exitOfflineMode()`
- **THEN** MUST 跳转到 `AuthView` 登录页
- **THEN** 用户 MUST 重新执行 Sign in with Apple 流程

#### Scenario: 用户选择继续离线
- **WHEN** 用户在网络恢复提示中点击 "继续离线"
- **THEN** App MUST 保持 `AppState.isOfflineMode == true`
- **THEN** MUST 关闭 Alert，继续在离线模式下使用
