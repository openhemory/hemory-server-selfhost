## Context

Current state:
- **iOS App**: Uses Sign in with Apple + JWT access token (15min) + opaque refresh token (30d). AuthManager implements automatic token refresh when access token expires or is about to expire (1min threshold).
- **Watch App**: No authentication. Cannot call backend APIs requiring user identity. Relies on WatchConnectivity for file transfer to iPhone.
- **Security concern**: Long-lived refresh tokens with automatic renewal allow prolonged access without re-authentication if tokens are compromised.
- **Offline limitation**: Network unavailable = cannot login, even though local data exists.

Constraints:
- Must maintain backward compatibility with existing backend auth endpoints (`/api/v1/auth/apple-login`, `/api/v1/auth/refresh`, `/api/v1/auth/logout`)
- iOS and watchOS have different UI capabilities (watchOS has limited Sign in with Apple support)
- WatchConnectivity is unreliable (requires iPhone nearby and reachable)
- Keychain data is device-specific unless App Group is configured

Stakeholders:
- End users: Need secure, convenient auth on both devices
- Backend: No changes required, existing JWT validation works
- Development: Breaking change to iOS auth flow requires careful migration

## Goals / Non-Goals

**Goals:**
- Enforce re-authentication on every app launch (iOS) for maximum security
- Support offline access to local data via biometric authentication (Face ID/Touch ID)
- Enable Watch App to independently authenticate and call backend APIs
- Sync tokens from iPhone to Watch for seamless experience when paired
- Remove automatic token refresh to prevent long-term token abuse

**Non-Goals:**
- Shared Keychain between iOS and Watch (deferred as optional optimization)
- Watch App offline biometric auth (Watch has limited local data, not a priority)
- Backend changes (use existing auth endpoints as-is)
- Token revocation list / blacklist (access tokens are short-lived, acceptable risk)

## Decisions

### Decision 1: Clear tokens on app launch (iOS only)

**Choice**: `AppDelegate.didFinishLaunchingWithOptions` clears all auth tokens from Keychain on every launch.

**Rationale**:
- Maximizes security: Even if refresh token is compromised, attacker must have physical device access on every use
- Simple implementation: Single call to `KeychainService.clearAllAuthData()` at launch
- User experience: One extra tap to Sign in with Apple per session (acceptable for security gain)

**Alternatives considered**:
- Time-based expiry (e.g., clear tokens after 24h): Rejected because it's less predictable and still allows multi-day access
- Biometric re-auth instead of clearing: Rejected because biometric can be bypassed on jailbroken devices

**Trade-off**: Slightly worse UX (must login every time) for significantly better security posture.

### Decision 2: Remove automatic token refresh

**Choice**: Delete `AuthManager.refreshTokens()`, `isTokenExpiringSoon()`, and all automatic refresh logic. When access token expires (401 from API), immediately clear tokens and redirect to login.

**Rationale**:
- Aligns with "clear on launch" strategy: No point in auto-refresh if tokens are cleared anyway
- Simplifies code: Removes complex refresh coordination, race conditions, and retry logic
- Security: Forces re-authentication through Apple ID, not just token exchange

**Alternatives considered**:
- Keep refresh for Watch only: Rejected for consistency (both platforms should behave similarly)
- Implement token blacklist: Rejected as over-engineering (short-lived access tokens mitigate risk)

**Trade-off**: User must re-login if access token expires mid-session (15min). Acceptable because most sessions are shorter, and re-login is fast with Sign in with Apple.

### Decision 3: Offline mode with biometric authentication (iOS only)

**Choice**: When network is unavailable, show "Offline Mode" button on AuthView. Tapping it triggers `LAContext.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics)`. On success, set `AppState.isAuthenticated = true` with a flag `isOfflineMode = true`. Offline mode restricts features to local-only (no API calls).

**Rationale**:
- Balances security and usability: Biometric auth is strong enough for local data access
- Leverages iOS platform capability: Face ID/Touch ID are secure enclave-backed
- Graceful degradation: User can still access recordings, transcripts, and other local data

**Alternatives considered**:
- Allow offline access without auth: Rejected (security risk if device is stolen)
- Cache last successful login for 24h: Rejected (defeats "clear on launch" security goal)

**Implementation**:
- Use `NWPathMonitor` to detect network availability
- Store offline mode flag in `AppState` (in-memory only, not persisted)
- UI shows "Offline Mode" badge, disables sync/upload features

### Decision 4: Watch App authentication strategy

**Choice**: Watch App implements a three-tier authentication model:
1. **Tier 1 - No Auth**: Recording operations work without any authentication
2. **Tier 2 - Apple Login**: Viewing local privacy data (recording list, playback, transcripts) requires Apple ID login
3. **Tier 3 - Token Auth**: Accessing cloud APIs (upload, transcription, sync) requires valid access_token

On successful login, both user identity and tokens are stored in Watch's Keychain. iPhone can also push tokens to Watch via WatchConnectivity.

**Rationale**:
- **Security layered by sensitivity**: Public operations (recording) → no auth; private data (local recordings) → Apple ID; cloud operations → full token auth
- **Local-first principle**: Core use case (recording) works offline and without login
- **Progressive authentication**: Only prompt login when user needs protected features
- **Privacy protection**: Local recordings are considered private data, require identity verification
- **Better UX**: User can start recording immediately, login when they want to review recordings

**Alternatives considered**:
- Single-tier auth (all or nothing): Rejected (blocks primary use case of quick recording)
- Two-tier auth (recording + local data free, only cloud needs auth): Rejected (local recordings contain private conversations, need protection)
- Force login before any Watch usage: Rejected (worst UX, blocks offline usage)

**Implementation**:
- Watch App always shows `WatchMainView` on launch (no auth gate)
- Recording button works without any authentication check
- When user taps "List" or tries to view recordings, check for Apple ID login (user_data in Keychain)
- When user tries cloud operations (upload, transcription), check for valid access_token
- Show `WatchAuthView` as modal sheet when authentication is required
- Watch App gets new `WatchAuthManager` with both Apple ID verification and token management
- WatchConnectivity adds `syncAuthTokens` message for seamless token sync from iPhone

### Decision 5: Token sync via WatchConnectivity

**Choice**: When iOS user logs in successfully, `AuthManager` calls `WatchConnectivityService.syncTokensToWatch(accessToken, refreshToken)`. This sends a message to Watch. Watch receives and stores tokens in its Keychain.

**Rationale**:
- Seamless UX: User logs in once on iPhone, Watch automatically authenticated
- Reliable: Uses existing WatchConnectivity infrastructure (already handles file transfers)
- Secure: Tokens are encrypted in transit by WatchConnectivity framework

**Alternatives considered**:
- Watch polls iPhone for tokens: Rejected (inefficient, drains battery)
- Use `transferUserInfo` instead of `sendMessage`: Rejected (not immediate, user might open Watch app before sync completes)

**Implementation**:
- iOS: `AuthManager.signInWithApple()` success → call `WatchConnectivityService.syncTokensToWatch()`
- Watch: `WatchSessionManager.session(_:didReceiveMessage:)` handles `syncAuthTokens` action
- Error handling: If Watch is unreachable, tokens are queued via `transferUserInfo` for eventual delivery

### Decision 6: Watch App token refresh strategy

**Choice**: Watch App keeps token refresh logic (unlike iOS). When access token expires, Watch automatically calls `/api/v1/auth/refresh` to get new tokens.

**Rationale**:
- Watch UX: Forcing re-login on Watch is more disruptive (smaller screen, harder to type)
- Security acceptable: Watch is physically worn, lower risk of token theft compared to iPhone left unattended
- Consistency with current backend: Refresh endpoint already exists and works

**Trade-off**: Slightly lower security on Watch (tokens can be refreshed for 30 days) vs. better UX.

## Risks / Trade-offs

### Risk: User frustration with frequent logins (iOS)
**Mitigation**: Sign in with Apple is fast (biometric + one tap). Communicate security benefit in UI. Monitor user feedback and adjust if needed.

### Risk: WatchConnectivity token sync fails
**Mitigation**: Watch App has independent login flow as fallback. User can manually login on Watch if sync doesn't work.

### Risk: Offline mode bypasses server-side auth checks
**Mitigation**: Offline mode is clearly labeled and restricts features to local-only. No API calls are made in offline mode. Biometric auth provides device-level security.

### Risk: Access token expires mid-session (15min)
**Mitigation**: Most user sessions are < 15min. If token expires, user is redirected to login (fast with Sign in with Apple). Consider increasing access token TTL to 30min if this becomes a pain point.

### Risk: Breaking change to existing iOS users
**Mitigation**: 
- Clear communication in release notes: "Enhanced security: You'll need to sign in each time you open the app"
- No data loss: Local data remains intact, only auth tokens are cleared
- Gradual rollout: Deploy to beta testers first, monitor feedback

### Trade-off: Watch keeps auto-refresh, iOS doesn't
**Rationale**: Different security/UX balance for each platform. Watch is worn (physical security), iOS is often left unattended (higher risk). Acceptable inconsistency.

## Migration Plan

### Phase 1: iOS Auth Changes (Breaking)
1. Update `AuthManager.swift`:
   - Remove `refreshTokens()`, `isTokenExpiringSoon()`, `refreshTask`, `decodeJWTPayload()`
   - Remove 1-minute pre-refresh logic in `ensureValidToken()`
   - Change `ensureValidToken()` to throw immediately if token is invalid (no refresh attempt)
2. Update `HemoryApp.swift`:
   - Add `AppDelegate.didFinishLaunchingWithOptions` → `KeychainService.shared.clearAllAuthData()`
3. Update `AuthView.swift`:
   - Add network monitoring with `NWPathMonitor`
   - Add "Offline Mode" button when network unavailable
   - Implement biometric auth flow with `LocalAuthentication.framework`
4. Update `AppState.swift`:
   - Add `isOfflineMode: Bool` flag
   - Update `checkAuthStatus()` to handle offline mode
5. Test:
   - Verify tokens are cleared on app launch
   - Verify 401 response triggers immediate logout
   - Verify offline mode works with Face ID/Touch ID
   - Verify online login still works

### Phase 2: Watch App Auth (New)
1. Create `WatchAuthManager.swift` (Apple ID login + token management with refresh logic)
2. Create `WatchKeychainService.swift` (same API as iOS version)
3. Create `WatchAuthView.swift` (Sign in with Apple button, shown as modal sheet)
4. Update `HemoryWatchApp.swift`:
   - Always show `WatchMainView` on launch (no auth gate)
   - Add auth state management with three-tier checks
5. Add navigation logic:
   - Tier 1: Recording button → no auth check
   - Tier 2: List/playback → check Apple ID login (user_data in Keychain)
   - Tier 3: Cloud operations → check valid access_token
   - Show `WatchAuthView` when auth required
6. Update `WatchSessionManager.swift`:
   - Add `syncAuthTokens` message handler
   - Store received tokens in Keychain
7. Test:
   - Verify Watch can record without any login
   - Verify accessing list prompts Apple ID login
   - Verify cloud operations require valid token
   - Verify Watch can login independently
   - Verify token refresh works on Watch
   - Verify Watch receives tokens from iPhone via WatchConnectivity

### Phase 3: Token Sync (Integration)
1. Update `WatchConnectivityService.swift` (iOS):
   - Add `syncTokensToWatch(accessToken:refreshToken:)` method
   - Send `syncAuthTokens` message via `sendMessage` (with `transferUserInfo` fallback)
2. Update `AuthManager.swift` (iOS):
   - Call `WatchConnectivityService.syncTokensToWatch()` after successful login
3. Test:
   - Verify tokens sync from iPhone to Watch after login
   - Verify Watch can use synced tokens to call backend APIs
   - Verify fallback works when Watch is unreachable

### Rollback Strategy
- If critical issues found post-deployment:
  1. Revert `AuthManager.swift` to restore auto-refresh logic
  2. Remove token clearing from `AppDelegate`
  3. Disable offline mode feature flag
- Watch App changes are additive (no rollback needed, users can continue without Watch auth)

### Deployment
- Deploy backend first (no changes, but verify existing endpoints work)
- Deploy iOS app update (breaking change, communicate in release notes)
- Deploy Watch app update (new feature, opt-in)
- Monitor error rates, login success rates, and user feedback for 1 week

## Open Questions

1. **Access token TTL**: Should we increase from 15min to 30min to reduce mid-session expirations?
   - **Decision needed by**: Before Phase 1 deployment
   - **Owner**: Backend team + Product

2. **Shared Keychain**: Should we implement App Group shared Keychain for seamless token sync?
   - **Decision needed by**: Phase 3 (can defer to future iteration)
   - **Owner**: iOS team

3. **Watch offline mode**: Do we need biometric auth for offline access on Watch?
   - **Decision needed by**: After Phase 2 user feedback
   - **Owner**: Product team

4. **Token sync retry logic**: How many times should iPhone retry token sync if Watch is unreachable?
   - **Decision needed by**: Phase 3 implementation
   - **Owner**: iOS team (suggest: 3 retries with exponential backoff, then use transferUserInfo)
