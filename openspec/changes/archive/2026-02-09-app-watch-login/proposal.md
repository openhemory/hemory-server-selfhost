## Why

1. **安全加固**：当前 iOS App 使用 refresh token 自动续期，用户长期不需要重新验证身份，存在 token 泄露后被长期滥用的风险。需要改为每次启动强制 Apple ID 验证，token 失效立即登出，确保用户身份安全。
2. **离线可用**：网络不可用时用户无法登录，但本地已有离线数据。需要支持 Face ID/Touch ID 本地验证后浏览离线数据。
3. **Watch App 缺失认证**：Watch App 没有任何认证机制，无法独立调用需要用户身份的后端 API（转录、声纹、Agent 服务），阻塞了 Watch 独立使用场景。同时，本地录音等隐私数据缺乏身份验证保护。

## What Changes

- **iOS App Auth Strategy (BREAKING)**:
  - **App 启动时清空 token**：每次打开 App 时清空 Keychain 中的 token，强制用户重新通过 Apple ID 验证身份
  - **Token 失效立即登出**：API 调用返回 401 时立即清空 token 并跳转登录页，不自动刷新
  - **离线模式支持**：网络不可用时，使用 iOS 本地生物识别（Face ID/Touch ID）验证身份，允许进入主界面浏览离线数据
  - 移除现有的 token 自动刷新逻辑（`AuthManager.refreshTokens()`）
  - 移除 token 过期前主动刷新逻辑（1 分钟预刷新）
- **Watch App**: Implement three-tier authentication model:
  - **Tier 1 (No Auth)**: Recording operations work without any authentication
  - **Tier 2 (Apple Login)**: Viewing local privacy data (recording list, playback, transcripts) requires Apple ID login
  - **Tier 3 (Token Auth)**: Accessing cloud APIs (upload, transcription, sync) requires valid access_token
  - Add login UI (Sign in with Apple button shown as modal sheet when needed)
  - Receive tokens from iPhone via WatchConnectivity, store in Keychain
  - Implement token refresh for cloud operations
- **WatchConnectivity**: Extend bidirectional sync to include auth token transfer (iPhone → Watch)
- **Shared Keychain**: Enable App Group to share tokens between iOS and Watch (optional optimization)
- **API Integration**: Update Watch App services (AzureBlobUploader, future transcription calls) to include Bearer token in Authorization header
- **Local Authentication**: Add biometric authentication (Face ID/Touch ID) for offline access to local data

## Capabilities

### New Capabilities
- `ios-auth-lifecycle`: iOS App 认证生命周期管理 — 启动清空 token、强制 Apple ID 登录、token 失效立即登出、无自动刷新
- `ios-offline-auth`: iOS App 离线认证 — 网络不可用时使用 Face ID/Touch ID 本地验证，允许浏览离线数据
- `watch-auth-ui`: Watch App 三层认证 UI — 录音无需认证、查看隐私数据需 Apple 登录、访问云端 API 需 token 验证
- `watch-token-storage`: Watch App Keychain service for storing access_token and refresh_token
- `watch-token-sync`: WatchConnectivity message protocol for syncing tokens from iPhone to Watch
- `watch-auth-manager`: Watch App authentication manager with Apple ID login, token refresh and validation logic

### Modified Capabilities
- `domain/auth/identity-session`: **BREAKING** — 移除 refresh token 自动刷新机制，改为 token 失效即登出；启动时清空 token 强制重新认证
- `domain/auth/session-management`: Extend to support Watch App sessions (device_info includes watchOS)
- `domain/sync/watch-phone-transfer`: Add auth token sync messages to existing WCSession protocol

## Impact

**Affected Code:**

iOS App:
- `app/Hemory/Data/Services/AuthManager.swift`: **BREAKING** — 移除 `refreshTokens()`、`isTokenExpiringSoon()` 自动刷新逻辑；启动时清空 token；token 失效立即登出
- `app/Hemory/HemoryApp.swift`: 启动时调用 token 清空，增加离线模式判断
- `app/Hemory/Presentation/Views/AuthView.swift`: 增加离线模式入口（Face ID/Touch ID）
- `app/Hemory/Data/Services/KeychainService.swift`: 保持不变，仅调用方式改变
- `app/Hemory/Data/Services/WatchConnectivityService.swift`: Add token push to Watch on login

Watch App:
- `app/Hemory Watch App/HemoryWatchApp.swift`: Add auth state check, show login view when not authenticated
- `app/Hemory Watch App/Services/`: New `WatchAuthManager.swift`, `WatchKeychainService.swift`
- `app/Hemory Watch App/Views/`: New `WatchAuthView.swift` for login UI
- `app/Hemory Watch App/Services/WatchSessionManager.swift`: Add token sync message handling
- `app/Hemory Watch App/Services/AzureBlobUploader.swift`: Add Authorization header with Bearer token (future enhancement)

**APIs:**
- iOS/Watch App will call existing `/api/v1/auth/apple-login`, `/api/v1/auth/logout` endpoints
- `/api/v1/auth/refresh` endpoint 保留但 iOS 端不再主动调用（Watch 端可选使用）
- No new backend endpoints required

**Dependencies:**
- iOS App needs `LocalAuthentication.framework` for Face ID/Touch ID offline auth
- Watch App needs `AuthenticationServices.framework` for Sign in with Apple
- Shared Keychain access group: `group.app.hemory` (requires entitlements update)

**Systems:**
- Router: No changes, existing auth endpoints support Watch clients
- Vault/Worker: No changes, JWT validation is client-agnostic
