## 1. iOS App - Auth Lifecycle Changes (BREAKING)

- [x] 1.1 Update `AuthManager.swift`: Remove `refreshTokens()` method
- [x] 1.2 Update `AuthManager.swift`: Remove `isTokenExpiringSoon()` method
- [x] 1.3 Update `AuthManager.swift`: Remove `refreshTask` property and cancellation logic
- [x] 1.4 Update `AuthManager.swift`: Remove `decodeJWTPayload()` method
- [x] 1.5 Update `AuthManager.swift`: Simplify `ensureValidToken()` to throw immediately if token invalid (no refresh)
- [x] 1.6 Update `AuthManager.swift`: Remove 1-minute pre-refresh logic
- [x] 1.7 Update `HemoryApp.swift`: Add `AppDelegate.didFinishLaunchingWithOptions` if not exists
- [x] 1.8 Update `HemoryApp.swift`: Call `KeychainService.shared.clearAllAuthData()` in `didFinishLaunchingWithOptions`
- [x] 1.9 Update `AuthManager.swift`: Modify `signInWithApple()` to optionally skip storing refresh_token
- [ ] 1.10 Test: Verify tokens are cleared on app launch
- [ ] 1.11 Test: Verify 401 response triggers immediate logout without refresh attempt

## 2. iOS App - Offline Authentication

- [x] 2.1 Add `import Network` and `import LocalAuthentication` to `AuthView.swift`
- [x] 2.2 Add `@State private var isNetworkAvailable: Bool = true` to `AuthView`
- [x] 2.3 Add `NWPathMonitor` setup in `AuthView.onAppear` to monitor network status
- [x] 2.4 Add "离线模式" button to `AuthView` (shown when `!isNetworkAvailable`)
- [x] 2.5 Implement biometric auth handler using `LAContext.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics)`
- [x] 2.6 Update `AppState.swift`: Add `@Published var isOfflineMode: Bool = false`
- [x] 2.7 Update `AppState.checkAuthStatus()` to handle offline mode flag
- [x] 2.8 Add offline mode badge to main UI (show when `isOfflineMode == true`)
- [x] 2.9 Disable sync/upload features in offline mode (gray out buttons)
- [x] 2.10 Add "退出离线模式" action in settings or offline badge
- [x] 2.11 Add network recovery prompt when network becomes available in offline mode
- [ ] 2.12 Test: Verify offline mode works with Face ID/Touch ID
- [ ] 2.13 Test: Verify offline mode restricts API calls
- [ ] 2.14 Test: Verify network recovery prompt appears

## 3. Watch App - Keychain Service

- [x] 3.1 Create `app/Hemory Watch App/Services/WatchKeychainService.swift`
- [x] 3.2 Implement `saveAccessToken(_:)` using Keychain with service="app.hemory.watch", account="jwt_access_token"
- [x] 3.3 Implement `getAccessToken()` to read from Keychain
- [x] 3.4 Implement `deleteAccessToken()` to remove from Keychain
- [x] 3.5 Implement `saveRefreshToken(_:)` using Keychain with account="jwt_refresh_token"
- [x] 3.6 Implement `getRefreshToken()` to read from Keychain
- [x] 3.7 Implement `deleteRefreshToken()` to remove from Keychain
- [x] 3.8 Implement `saveUserData(_:)` to store User object (JSON encoded)
- [x] 3.9 Implement `getUserData()` to read and decode User object
- [x] 3.10 Implement `deleteUserData()` to remove user data
- [x] 3.11 Implement `clearAllAuthData()` to delete all tokens and user data
- [x] 3.12 Set `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` for all Keychain items
- [ ] 3.13 Test: Verify tokens can be saved and retrieved from Keychain
- [ ] 3.14 Test: Verify clearAllAuthData() is idempotent

## 4. Watch App - Auth Manager

- [x] 4.1 Create `app/Hemory Watch App/Services/WatchAuthManager.swift` as actor
- [x] 4.2 Implement `isAuthenticated()` checking for refresh_token in Keychain
- [x] 4.3 Implement `getCurrentUser()` reading from Keychain
- [x] 4.4 Implement `signInWithApple(credential:)` calling POST /api/v1/auth/apple-login
- [x] 4.5 Store tokens and user data to WatchKeychainService after successful login
- [x] 4.6 Implement `ensureValidToken()` with token expiry check (decode JWT payload)
- [x] 4.7 Implement `refreshTokens()` calling POST /api/v1/auth/refresh
- [x] 4.8 Add refresh task coalescing to prevent concurrent refresh requests
- [x] 4.9 Implement `signOut()` calling DELETE /api/v1/auth/logout (best effort)
- [x] 4.10 Clear all Keychain data in `signOut()`
- [x] 4.11 Handle 401 from refresh endpoint by clearing tokens and throwing notAuthenticated
- [x] 4.12 Add `EnvironmentConfig` for Watch to use `https://hemory.net` in DEBUG mode
- [ ] 4.13 Test: Verify Watch can login independently via Apple ID
- [ ] 4.14 Test: Verify token refresh works on Watch
- [ ] 4.15 Test: Verify 401 triggers logout

## 5. Watch App - Auth UI

- [x] 5.1 Create `app/Hemory Watch App/Views/WatchAuthView.swift`
- [x] 5.2 Add Hemory logo and app name to WatchAuthView
- [x] 5.3 Add `SignInWithAppleButton` to WatchAuthView
- [x] 5.4 Add prompt text: "登录以查看您的录音" or "登录以访问云端功能" (context-dependent)
- [x] 5.5 Implement `handleSignIn(_:)` to extract identity token from ASAuthorizationAppleIDCredential
- [x] 5.6 Call `WatchAuthManager.signInWithApple(credential:)` on successful authorization
- [x] 5.7 Show loading indicator during login
- [x] 5.8 Show error alert on login failure (skip alert if user cancels)
- [x] 5.9 Update `HemoryWatchApp.swift`: Add `@StateObject private var authState = WatchAuthState()`
- [x] 5.10 Update `HemoryWatchApp.swift`: Always show WatchMainView on launch (no auth check)
- [x] 5.11 Create `WatchAuthState` ObservableObject with `isAppleLoggedIn` and `hasValidToken` flags
- [x] 5.12 Add Tier 1 check: Recording button → no auth required
- [x] 5.13 Add Tier 2 check: List/playback button → check `isAppleLoggedIn` (user_data in Keychain)
- [x] 5.14 Add Tier 3 check: Cloud operations → check `hasValidToken` (access_token in Keychain)
- [x] 5.15 Show WatchAuthView as sheet when Tier 2 or Tier 3 auth required
- [ ] 5.16 Test: Verify Watch allows recording without any login
- [ ] 5.17 Test: Verify accessing list prompts Apple ID login
- [ ] 5.18 Test: Verify cloud operations check for valid token
- [ ] 5.19 Test: Verify Watch shows all features after successful login

## 6. Token Sync - iPhone to Watch

- [x] 6.1 Update `WatchConnectivityService.swift` (iOS): Add `syncTokensToWatch(accessToken:refreshToken:)` method
- [x] 6.2 Implement `syncTokensToWatch`: Check if WCSession is activated and Watch is paired
- [x] 6.3 Implement `syncTokensToWatch`: Use `sendMessage` with action="syncAuthTokens" if Watch is reachable
- [x] 6.4 Implement `syncTokensToWatch`: Fallback to `transferUserInfo` if Watch not reachable
- [x] 6.5 Message format: `{ "action": "syncAuthTokens", "accessToken": "...", "refreshToken": "...", "timestamp": <unix> }`
- [x] 6.6 Update `AuthManager.swift` (iOS): Call `WatchConnectivityService.syncTokensToWatch()` after successful login
- [x] 6.7 Update `WatchSessionManager.swift` (Watch): Add handler for "syncAuthTokens" action in `handleIncomingMessage`
- [x] 6.8 Extract accessToken and refreshToken from message
- [x] 6.9 Store tokens to WatchKeychainService
- [x] 6.10 Update WatchAuthManager cached state
- [x] 6.11 If Watch is on login page, trigger navigation to main view
- [ ] 6.12 Test: Verify tokens sync from iPhone to Watch after iPhone login
- [ ] 6.13 Test: Verify Watch can use synced tokens to call backend APIs
- [ ] 6.14 Test: Verify fallback to transferUserInfo when Watch unreachable

## 7. Entitlements and Configuration

- [x] 7.1 Add `AuthenticationServices.framework` to Watch App target
- [x] 7.2 Add `LocalAuthentication.framework` to iOS App target
- [x] 7.3 Update iOS App entitlements: Add Sign in with Apple capability (if not already present)
- [x] 7.4 Update Watch App entitlements: Add Sign in with Apple capability
- [x] 7.5 (Optional) Add App Group entitlement `group.app.hemory` to both iOS and Watch targets for shared Keychain
- [x] 7.6 Update Info.plist (iOS): Add `NSFaceIDUsageDescription` for biometric auth
- [x] 7.7 Verify DEBUG mode uses `https://hemory.net` for both iOS and Watch

## 8. Testing and Validation

- [ ] 8.1 Test iOS: Launch app, verify tokens cleared, login required
- [ ] 8.2 Test iOS: Login with Apple ID, verify access to main interface
- [ ] 8.3 Test iOS: Trigger 401 (e.g., manually expire token), verify immediate logout
- [ ] 8.4 Test iOS: Disable network, verify offline mode button appears
- [ ] 8.5 Test iOS: Use Face ID in offline mode, verify access to local data
- [ ] 8.6 Test iOS: Verify sync/upload disabled in offline mode
- [ ] 8.7 Test Watch Tier 1: Launch app, verify recording works without any login
- [ ] 8.8 Test Watch Tier 2: Access list view without Apple login, verify login prompt appears
- [ ] 8.9 Test Watch Tier 2: Login with Apple ID, verify can view local recordings
- [ ] 8.10 Test Watch Tier 3: Try cloud operation without token, verify login prompt
- [ ] 8.11 Test Watch Tier 3: Login to get token, verify cloud operations work
- [ ] 8.12 Test Watch: Verify token refresh works after 15 minutes
- [ ] 8.13 Test Watch: Receive tokens from iPhone, verify automatic access to all features
- [ ] 8.14 Test Watch: Verify independent login works when iPhone not nearby
- [ ] 8.15 Test: Verify iOS and Watch can be logged in simultaneously with separate sessions
- [ ] 8.16 Test: Logout on iOS, verify Watch session remains active
- [ ] 8.17 Test: Logout on Watch, verify iOS session remains active
- [ ] 8.18 Test: Logout on Watch, verify recording still works (Tier 1)
- [ ] 8.19 Test: Logout on Watch, verify list access requires re-login (Tier 2)

## 9. Documentation and Cleanup

- [x] 9.1 Update release notes: Document breaking change (login required on every launch)
- [x] 9.2 Update release notes: Document new offline mode feature
- [x] 9.3 Update release notes: Document Watch App login capability
- [x] 9.4 Remove unused refresh token logic from iOS codebase
- [x] 9.5 Add code comments explaining security rationale for token clearing
- [x] 9.6 Verify no sensitive data (tokens) logged in console output
