## 1. KeychainService 扩展

- [x] 1.1 新增 `saveLastAppleUserId(_ id: String)` 和 `getLastAppleUserId() -> String?` 方法，key 为 `last_apple_user_id`
- [x] 1.2 新增 `clearAuthTokens()` 方法，仅清空 access_token 和 refresh_token，不清空 `last_apple_user_id` 和 `user_data`
- [x] 1.3 修改 `clearAllAuthData()` 保留 `last_apple_user_id`（仅在用户主动登出时调用，也保留此字段）

## 2. FileSystemService 适配用户隔离

- [x] 2.1 新增 `currentUserHash() -> String?` 方法：从 Keychain 读取 `last_apple_user_id`，计算 SHA-256 前 16 位 hex
- [x] 2.2 修改 `baseDirectory` 属性：有用户时返回 `Documents/Hemory/users/<hashed_user_id>/`，无用户时降级返回 `Documents/Hemory/`
- [x] 2.3 修改 `ensureDirectoryStructure()` 方法：在用户目录下创建 conversations、cache、voiceprints 子目录
- [x] 2.4 验证 `sessionDirectoryURL`、`createSessionDirectory`、`listSessionDirectories` 等方法自动使用新的 baseDirectory

## 3. 数据迁移

- [x] 3.1 新增 `UserDataMigrationService`：检测旧目录结构（`Documents/Hemory/conversations/` 存在且 `Documents/Hemory/users/` 不存在）
- [x] 3.2 实现迁移逻辑：将 conversations/、cache/、voiceprints/、task_queue.json 移动到 `users/<hashed_user_id>/` 下
- [x] 3.3 实现迁移失败处理：记录错误日志，保留原目录，下次启动重试
- [x] 3.4 在 `AppDelegate.didFinishLaunchingWithOptions` 中调用迁移（在 token 清空之后、auth 检查之前）

## 4. AuthManager 修改

- [x] 4.1 修改 `clearTokensOnLaunch()`：调用 `KeychainService.clearAuthTokens()` 替代 `clearAllAuthData()`，保留 `last_apple_user_id` 和 `user_data`
- [x] 4.2 修改 `signInWithApple(credential:)` 方法：成功获取 credential 后立即保存 `credential.user` 到 Keychain `last_apple_user_id`
- [x] 4.3 修改 `loginToBackend()` 的 URLRequest：设置 `timeoutInterval = 10`
- [x] 4.4 新增 `signInWithApple(credential:)` 中 router 调用失败的错误分类：区分 401/403（身份被拒）和网络错误/超时/5xx（router 不可用）
- [x] 4.5 新增 `enterOfflineModeWithCredential(_ credential: ASAuthorizationAppleIDCredential)` 方法：保存 Apple User ID，构建 User 对象
- [x] 4.6 新增 `enterOfflineModeWithLastUser()` 方法：从 Keychain 读取 `last_apple_user_id` 和 `user_data`，构建 User 对象

## 5. AppState 修改

- [x] 5.1 修改 `enterOfflineMode()` 方法：接受 `User?` 参数，设置 `currentUser`
- [x] 5.2 新增 `showRouterUnavailablePrompt` 状态变量：控制 router 不可用时的 Alert 显示
- [x] 5.3 新增 `pendingAppleCredential` 临时变量：保存 Apple Sign In 成功但 router 失败时的 credential，供离线模式使用

## 6. AuthView UI 修改

- [x] 6.1 修改 `handleSignIn()` 方法：router 调用失败时设置 `appState.showRouterUnavailablePrompt = true`，而非显示"登录失败"
- [x] 6.2 新增 router 不可用 Alert：包含"离线模式"和"重试"两个按钮
- [x] 6.3 修改离线模式按钮显示条件：网络不可用时，仅在 Keychain 中存在 `last_apple_user_id` 时显示
- [x] 6.4 修改 `handleOfflineAuth()` 方法：Face ID 成功后从 Keychain 读取用户信息，调用 `appState.enterOfflineMode(user:)`

## 7. HemoryApp 修改

- [x] 7.1 新增 router 不可用 Alert（`.alert` modifier）：绑定 `appState.showRouterUnavailablePrompt`
- [x] 7.2 Alert "离线模式" 按钮：触发 Face ID 验证 → 成功后调用 `appState.enterOfflineMode(user:)`
- [x] 7.3 Alert "重试" 按钮：重新调用 router 登录

## 8. 其他 Service 适配

- [x] 8.1 检查 `LocalSearchService` 的 `dbPath`：确保使用 `FileSystemService.baseDirectory` 而非硬编码路径
- [x] 8.2 检查 `TaskQueue` 的 `persistenceURL`：确保使用用户隔离目录
- [x] 8.3 检查 `CalendarSyncManager` 的 `dbPath`：确保使用用户隔离目录
- [x] 8.4 检查 `iCloudSyncService`：确保同步路径包含用户目录结构
- [x] 8.5 检查 `VoiceprintProfile.localDirectory`：确保使用用户隔离目录

## 9. 测试验证

- [x] 9.1 测试场景：正常在线登录 → router 可用 → 进入主界面（回归）
- [x] 9.2 测试场景：Apple Sign In 成功 → router 超时 → 提示离线模式 → Face ID → 进入主界面
- [x] 9.3 测试场景：网络完全不可用 → 显示离线模式按钮 → Face ID → 加载上次用户数据
- [x] 9.4 测试场景：首次使用 + 网络不可用 → 不显示离线模式按钮
- [x] 9.5 测试场景：用户 A 登录 → 登出 → 用户 B 登录 → 仅看到用户 B 的数据
- [x] 9.6 测试场景：旧版本升级 → 数据自动迁移到用户目录
