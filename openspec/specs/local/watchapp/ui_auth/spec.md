# spec.local.watchapp.ui_auth

> Watch App 登录界面：三层认证策略 — 录音无需认证、查看隐私数据需 Apple 登录、访问云端 API 需 token 验证

## Actors

| 端 | 职责 |
|----|------|
| **watchapp** | 显示登录 UI，处理 Apple ID 登录交互，管理三层认证状态 |

## ADDED Requirements

### Requirement: 三层认证策略
Watch App SHALL 实现三层认证策略：录音无需认证、查看本地隐私数据需 Apple 登录、访问云端 API 需 token 验证。

#### Scenario: 第一层 - 录音操作无需认证
- **WHEN** 用户启动 Watch App 或点击录音按钮
- **THEN** App MUST 允许录音操作（无需任何认证）
- **THEN** App MUST 允许停止录音
- **THEN** App MUST 将录音文件保存到本地存储

#### Scenario: 第二层 - 查看本地隐私数据需 Apple 登录
- **WHEN** 用户尝试访问录音列表、播放历史录音、查看转录文本等本地隐私数据
- **THEN** 如果用户未通过 Apple ID 登录，App MUST 弹出 `WatchAuthView` 登录页（作为 sheet）
- **THEN** 登录页 MUST 显示提示："登录以查看您的录音"
- **THEN** 用户完成 Apple ID 登录后 MUST 允许访问本地隐私数据

#### Scenario: 第三层 - 访问云端 API 需 token 验证
- **WHEN** 用户尝试上传录音、请求转录等需要后端 API 的操作
- **THEN** App MUST 检查 Keychain 中是否有有效的 access_token
- **THEN** 如果无 token 或 token 失效，App MUST 提示用户登录以获取 token
- **THEN** 登录成功后 App MUST 使用 token 调用后端 API

### Requirement: Watch 登录界面
Watch App SHALL 提供 Sign in with Apple 登录界面。

#### Scenario: 访问隐私数据时显示登录页
- **WHEN** 用户未登录且尝试访问录音列表或其他本地隐私数据
- **THEN** App MUST 显示 `WatchAuthView` 登录页（作为 sheet 或 fullScreenCover）
- **THEN** 登录页 MUST 包含 Hemory Logo
- **THEN** 登录页 MUST 包含 Sign in with Apple 按钮
- **THEN** 登录页 MUST 显示提示文字："登录以查看您的录音"

#### Scenario: 已登录时完整功能
- **WHEN** 用户已通过 Apple ID 登录且 Keychain 中有有效 token
- **THEN** App MUST 允许访问所有功能（录音、列表、云端上传等）
- **THEN** App MUST NOT 再次显示登录页

#### Scenario: 仅 Apple 登录但无 token
- **WHEN** 用户已通过 Apple ID 登录但 Keychain 中无有效 token（token 过期或被清空）
- **THEN** App MUST 允许查看本地隐私数据（录音列表、播放等）
- **THEN** App MUST 在用户尝试云端操作时提示："需要重新登录以访问云端功能"
- **THEN** 用户重新登录后 MUST 获得新的 token

### Requirement: Sign in with Apple 交互
Watch App SHALL 使用 `ASAuthorizationController` 实现 Apple ID 登录。

#### Scenario: 用户点击登录按钮
- **WHEN** 用户在 `WatchAuthView` 点击 Sign in with Apple 按钮
- **THEN** App MUST 调用 `ASAuthorizationAppleIDProvider` 发起授权请求
- **THEN** 请求 MUST 包含 `requestedScopes: [.fullName, .email]`
- **THEN** App MUST 显示加载指示器

#### Scenario: 登录成功
- **WHEN** Apple ID 授权成功返回 `ASAuthorizationAppleIDCredential`
- **THEN** App MUST 提取 identity token
- **THEN** App MUST 调用 `WatchAuthManager.signInWithApple(credential:)` 完成后端验证
- **THEN** 成功后 App MUST 跳转到主界面

#### Scenario: 登录失败
- **WHEN** Apple ID 授权失败或后端验证失败
- **THEN** App MUST 显示错误提示（使用 watchOS alert）
- **THEN** App MUST 保持在登录页
- **THEN** 用户取消登录时 MUST NOT 显示错误提示

### Requirement: 认证状态管理
Watch App SHALL 根据认证状态决定功能可用性，实现三层权限控制。

#### Scenario: 启动时不强制登录
- **WHEN** Watch App 启动
- **THEN** App MUST 始终显示 `WatchMainView`（无论是否已认证）
- **THEN** App MUST 允许录音功能（第一层：无需认证）

#### Scenario: 启动时静默刷新 token
- **WHEN** Watch App 启动且 Keychain 中有 refresh token 但 access token 已过期
- **THEN** App MUST 静默使用 refresh token 刷新 access token（不弹登录页）
- **THEN** 刷新成功后 MUST 更新 hasValidToken 状态
- **THEN** 刷新失败时 MUST NOT 弹出登录页，仅记录日志

#### Scenario: 进入隐私界面时 Apple 验证并刷新 token
- **WHEN** 用户进入录音列表（隐私界面）
- **THEN** App MUST 检查是否已通过 Apple ID 登录
- **THEN** 如果未登录，App MUST 弹出 `WatchAuthView` 作为 modal sheet
- **THEN** 如果已登录且有 refresh token，App MUST 在后台静默刷新 token（不阻塞 UI）
- **THEN** 用户可以选择登录或取消返回录音界面

#### Scenario: 访问云端 API 时检查 token
- **WHEN** 用户尝试上传录音、请求转录等云端操作
- **THEN** App MUST 检查 Keychain 中是否有有效的 access_token
- **THEN** 如果无 token 或 token 失效，App MUST 提示登录
- **THEN** 登录成功后 App MUST 使用 token 调用后端 API

#### Scenario: 登出后保持录音功能
- **WHEN** 用户在 Watch App 中触发登出或 token 失效
- **THEN** App MUST 清空所有认证状态（token 和 user_data）
- **THEN** App MUST 保持在主界面
- **THEN** App MUST 继续允许录音功能（第一层）
- **THEN** 访问列表等功能时 MUST 再次提示登录（第二层）
- **THEN** 访问云端功能时 MUST 再次提示登录（第三层）

### Requirement: 上传认证失败后手动重新登录
当上传过程中 session/token 失效导致认证失败时，App SHALL 提供手动重新登录入口，避免反复自动弹出登录页。

#### Scenario: 首次认证失败自动弹出登录
- **WHEN** 上传过程中认证失败，用户点击 Upload 按钮尝试重新上传
- **THEN** App MUST 通过 `requireValidToken` 自动弹出登录 sheet

#### Scenario: 首次重新登录失败后禁用自动登录
- **WHEN** 用户在自动弹出的登录 sheet 中登录失败或取消（sheet 关闭但 token 仍无效）
- **THEN** App MUST 禁用后续 Upload 按钮的自动登录弹出（设置 `authAutoLoginDisabled = true`）
- **THEN** 用户点击 Upload 按钮时 MUST NOT 弹出登录 sheet
- **THEN** 用户只能通过录音列表中的 "Re-login" 按钮手动触发重新登录

#### Scenario: 手动重新登录成功后恢复正常流程
- **WHEN** 用户通过 "Re-login" 按钮手动触发登录且登录成功
- **THEN** App MUST 重置 `authAutoLoginDisabled = false`
- **THEN** App MUST 自动刷新上传状态并恢复上传队列
- **THEN** 后续 Upload 按钮恢复正常的自动登录弹出行为
