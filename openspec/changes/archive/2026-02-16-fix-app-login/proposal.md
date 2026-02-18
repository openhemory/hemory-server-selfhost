## Why
1

当前 iOS App 在启动时强制清空 token 并要求 Apple ID 登录，如果 router 连接不可用（网络故障、服务器维护等），用户无法进入主界面访问本地数据。这违背了 Local-First 原则，降低了离线可用性。用户需要在 router 不可用时仍能通过 Apple 本地认证（Face ID/Touch ID）访问离线数据，同时保持数据与 iOS 当前登录用户的关联关系，支持多用户切换时加载对应用户的本地数据。

## What Changes

- **修改 iOS App 启动认证流程**：router 连接失败时，允许通过 Apple 本地认证（Face ID/Touch ID）进入主界面，而非阻塞在登录页
- **保持用户数据隔离**：本地数据与 Apple User ID 绑定，切换 Apple 账号登录时自动加载对应用户的本地数据
- **区分在线/离线认证状态**：在线认证通过 router 验证 Apple identity token，离线认证仅通过本地生物识别 + Apple User ID 验证
- **离线模式功能限制保持不变**：离线模式下仍禁用上传、转录、Agent 等需要后端的功能

## Capabilities

### New Capabilities
- `graceful-offline-login`: iOS App 在 router 不可用时的优雅降级登录流程，允许通过 Apple 本地认证进入主界面

### Modified Capabilities
- `app_auth-lifecycle`: 修改启动认证逻辑，router 连接失败时不阻塞登录流程
- `app_offline-auth`: 扩展离线认证场景，支持 router 不可用时的本地认证
- `inf_local-first`: 增强本地数据与 Apple User ID 的绑定关系，支持多用户数据隔离

## Impact

**Affected Code**:
- `app/Hemory/Data/Services/AuthManager.swift` — 修改 `signInWithApple` 方法，router 调用失败时降级到本地认证
- `app/Hemory/HemoryApp.swift` — 修改 `AppState.checkAuthStatus()` 和 `enterOfflineMode()` 逻辑，支持离线模式下的用户身份识别
- `app/Hemory/Presentation/Views/AuthView.swift` — 调整 UI 逻辑，router 不可用时显示离线登录选项
- `app/Hemory/Data/Services/KeychainService.swift` — 可能需要存储 Apple User ID 用于离线模式下的用户识别

**Affected Specs**:
- `spec.local.iosapp.app_auth-lifecycle` — 启动认证流程变更
- `spec.local.iosapp.app_offline-auth` — 离线认证场景扩展
- `spec.local.iosapp.inf_local-first` — 本地数据与用户绑定关系

**Dependencies**:
- 依赖 Apple LocalAuthentication 框架（Face ID/Touch ID）
- 依赖 Apple AuthenticationServices 框架（Sign in with Apple）
- 不影响 router、worker、vault 等后端服务

**Security Considerations**:
- 离线模式下仅通过生物识别验证，无 router 服务端验证，需确保本地数据访问安全
- Apple User ID 存储在 Keychain 中，用于离线模式下的用户身份识别
- 多用户切换时需确保数据隔离，避免用户 A 访问用户 B 的本地数据
