# spec.local.iosapp.app_auth-lifecycle

> iOS App 认证生命周期：启动时恢复已保存的会话、token 过期时自动续期、续期失败时要求 Apple ID 登录、router 失败时支持离线降级

## Requirements

### Requirement: 启动时恢复会话
iOS App SHALL 在启动时检查 Keychain 中已保存的 token，有效则自动恢复会话直接进入主界面。

#### Scenario: App 冷启动且 access token 有效
- **WHEN** iOS App 执行 `AppDelegate.didFinishLaunchingWithOptions`
- **THEN** App MUST 调用 `AuthManager.restoreSessionOnLaunch()` 检查 Keychain 中的 access_token
- **WHEN** access_token 存在且未过期（JWT exp > 当前时间）
- **THEN** App MUST 将 token 加载到内存缓存
- **THEN** App MUST 从 Keychain 恢复 user_data 到内存缓存
- **THEN** App MUST 从 Keychain 恢复 vault_bound 状态（nil 视为 true，兼容迁移用户）
- **THEN** `AppState.isAuthenticated` MUST 为 `true`
- **THEN** App MUST 直接显示主界面，跳过登录页

#### Scenario: App 冷启动且 access token 过期但有 refresh token
- **WHEN** iOS App 执行 `AppDelegate.didFinishLaunchingWithOptions`
- **WHEN** access_token 不存在或已过期
- **WHEN** Keychain 中存在非空的 refresh_token
- **THEN** App MUST 恢复 session 状态（加载 user_data、vault_bound）
- **THEN** `AppState.isAuthenticated` MUST 为 `true`
- **THEN** App MUST 直接显示主界面，实际 API 请求时通过 `ensureValidToken()` 自动续期

#### Scenario: App 冷启动且无有效 token
- **WHEN** iOS App 执行 `AppDelegate.didFinishLaunchingWithOptions`
- **WHEN** access_token 不存在或已过期
- **WHEN** refresh_token 不存在或为空
- **THEN** App MUST 清空 Keychain 中的 access_token 和 refresh_token
- **THEN** App MUST NOT 清空 `last_apple_user_id`（用于离线模式用户识别）
- **THEN** App MUST NOT 清空 `user_data`（用于离线模式显示用户信息）
- **THEN** `AppState.isAuthenticated` MUST 为 `false`
- **THEN** App MUST 显示 `AuthView` 登录页

#### Scenario: App 从后台恢复不重新检查 token
- **WHEN** iOS App 从后台恢复到前台（`scenePhase` 从 `.background` 变为 `.active`）
- **THEN** App MUST NOT 重新执行会话恢复
- **THEN** 如果 token 仍然有效，用户 MUST 保持在主界面

### Requirement: Apple ID 登录（token 过期或缺失时）
iOS App SHALL 在 token 过期或缺失时要求用户通过 Sign in with Apple 重新验证身份。

#### Scenario: 正常登录流程（router 可用）
- **WHEN** 用户在 `AuthView` 点击 Sign in with Apple 按钮
- **THEN** App MUST 调用 `ASAuthorizationController` 获取 Apple identity token
- **THEN** App MUST 将 `credential.user`（Apple User ID）保存到 Keychain `last_apple_user_id`
- **THEN** App MUST 发送 identity token 到 `POST /api/v1/auth/apple-login`（超时 10 秒）
- **THEN** 登录成功后 App MUST 将 access_token 和 refresh_token 存储到 Keychain
- **THEN** `AppState.isAuthenticated` MUST 设为 `true`
- **THEN** `AppState.isOfflineMode` MUST 设为 `false`
- **THEN** App MUST 跳转到主界面

#### Scenario: 登录降级流程（router 不可用）
- **WHEN** 用户点击 Sign in with Apple 成功获得 credential
- **WHEN** 调用 `POST /api/v1/auth/apple-login` 失败（网络错误、超时、HTTP 5xx）
- **THEN** App MUST 显示离线模式提示（参见 graceful-offline-login spec）
- **THEN** App MUST NOT 将此场景视为"登录失败"
- **THEN** App MUST 保留从 credential 获取的 Apple User ID

#### Scenario: 登录失败（Apple 验证被拒）
- **WHEN** 用户点击 Sign in with Apple 但后端返回 HTTP 401/403
- **THEN** App MUST 显示错误提示 "登录失败，请重试"
- **THEN** App MUST 保持在 `AuthView` 登录页
- **THEN** App MUST NOT 提供离线模式入口（身份验证被服务端拒绝）

### Requirement: Access Token 自动续期
iOS App SHALL 在 access token 过期时自动使用 refresh token 续期，续期失败才触发登出。

#### Scenario: ensureValidToken 自动续期
- **WHEN** 调用 `AuthManager.ensureValidToken()` 且 access token 已过期
- **WHEN** Keychain 中存在非空的 refresh_token
- **THEN** App MUST 调用 `POST /api/v1/auth/refresh`（body: `{"refresh_token": "..."}`)
- **THEN** 续期成功后 MUST 保存新的 access_token 和 refresh_token 到 Keychain（rotation）
- **THEN** MUST 更新 vault_bound 和 vault_endpoint（如有变更）
- **THEN** MUST 同步新 token 到 Watch App
- **THEN** MUST 返回新的 access_token 给调用方

#### Scenario: 续期失败 — refresh token 无效
- **WHEN** 调用 `POST /api/v1/auth/refresh` 返回 HTTP 401
- **THEN** App MUST 调用 `handleUnauthorized()` 清空所有认证数据
- **THEN** App MUST 通知 UI 跳转到登录页

#### Scenario: 续期失败 — Router 不可用
- **WHEN** 调用 `POST /api/v1/auth/refresh` 失败（网络错误、超时、HTTP 5xx）
- **THEN** App MUST 调用 `handleUnauthorized()` 触发登出
- **THEN** 离线模式下此行为 MUST 被 UI 层忽略

#### Scenario: 无 refresh token 时直接登出
- **WHEN** 调用 `ensureValidToken()` 且 access token 已过期
- **WHEN** Keychain 中无 refresh_token 或为空
- **THEN** App MUST 调用 `handleUnauthorized()` 并抛出 `AuthError.notAuthenticated`

### Requirement: HTTP 401 处理
iOS App SHALL 在 API 调用返回 401 时立即清空 token 并跳转到登录页。离线模式下 SHALL 忽略 token 失效通知。

#### Scenario: API 返回 401 触发登出
- **WHEN** 任何 API 调用返回 HTTP 401
- **WHEN** `AppState.isOfflineMode == false`
- **THEN** App MUST 调用 `AuthManager.handleUnauthorized()` 清空所有 token
- **THEN** `AppState.isAuthenticated` MUST 设为 `false`
- **THEN** App MUST 跳转到 `AuthView` 登录页

#### Scenario: 离线模式下忽略 token 失效通知
- **WHEN** `AppState.isOfflineMode == true`
- **WHEN** `authSessionInvalidated` 通知被触发（由 `ensureValidToken()` 失败引起）
- **THEN** App MUST 忽略该通知，MUST NOT 重置 `isAuthenticated`
- **THEN** App MUST 保持在主界面，MUST NOT 跳转到登录页
- **THEN** 离线模式下无有效 token 是预期行为，各服务调用 `ensureValidToken()` 失败后应静默降级

#### Scenario: 非 401 错误不触发登出
- **WHEN** API 调用返回 HTTP 500、503 或网络超时
- **THEN** App MUST NOT 清空 token
- **THEN** App MUST NOT 跳转到登录页
- **THEN** App MUST 显示适当的错误提示

### Requirement: Token 与会话状态存储
iOS App SHALL 持久化 access_token、refresh_token 和 vault_bound 状态到 Keychain，支持跨启动恢复会话。

#### Scenario: 登录成功后存储
- **WHEN** 登录成功获得 TokenResponse
- **THEN** App MUST 将 access_token 存储到 Keychain
- **THEN** App MUST 将 refresh_token 存储到 Keychain
- **THEN** App MUST 将 vault_bound 状态存储到 Keychain
- **THEN** App MUST 将 user 信息存储到 Keychain
- **THEN** App MUST 将 Apple User ID 存储到 Keychain `last_apple_user_id`

#### Scenario: 续期后更新存储
- **WHEN** refresh token 续期成功获得新的 TokenResponse
- **THEN** App MUST 用新的 access_token 覆盖 Keychain 中的旧值
- **THEN** App MUST 用新的 refresh_token 覆盖 Keychain 中的旧值（rotation）
- **THEN** App MUST 更新 vault_bound 和 vault_endpoint（如有变更）

#### Scenario: Vault 绑定状态变更后存储
- **WHEN** `AuthManager.setVaultBound()` 被调用（绑定成功后）
- **THEN** App MUST 将新的 vault_bound 状态持久化到 Keychain

#### Scenario: Vault 绑定状态恢复（迁移兼容）
- **WHEN** 启动恢复会话时 Keychain 中无 vault_bound 记录（迁移用户）
- **WHEN** access_token 或 refresh_token 有效
- **THEN** App MUST 将 vault_bound 默认视为 `true`（避免误弹 Vault 设置向导）

#### Scenario: 登出时清空
- **WHEN** 触发登出（手动或 401）
- **THEN** App MUST 清空 Keychain 中的 access_token、refresh_token、user_data、vault_bound、vault_endpoint
- **THEN** App MUST NOT 清空 `last_apple_user_id`（保留用于下次离线登录）
