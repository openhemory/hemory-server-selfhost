## Why

需要建立一套严谨、安全可靠的登录认证体系，第一阶段支持 iPhone 的 Apple ID 登录，在 router 服务中维护 Token 和 Session，worker、vault 服务依赖 Session 来确定用户身份。这是构建多用户系统的基础设施。

## What Changes

- **router**: 完善 Apple ID 登录流程，实现 JWT Token 签发、Session 管理、Token 刷新机制
- **router**: 实现基于 Redis 的 Session 存储，支持滑动过期（24小时）
- **router**: 提供认证中间件，验证 Bearer Token 并注入 user_id
- **vault**: 集成认证中间件，所有摄入接口需要 Token 认证
- **worker**: 传递 user_id 到 vault 摄入接口
- **iosapp**: 实现 Apple ID 登录 UI，Token 存储到 Keychain，自动刷新 Token

## Capabilities

### New Capabilities
- `apple-id-login`: Apple ID 登录流程，包括白名单验证、Token 签发、Session 创建
- `session-management`: Session 生命周期管理，包括创建、查询、刷新、过期、删除
- `token-refresh`: Token 自动刷新机制，支持滑动过期窗口
- `auth-middleware`: 认证中间件，验证 Token 并注入 user_id 到请求上下文

### Modified Capabilities
- `spec.domain.auth.identity-session`: 补充完整的认证和会话管理需求
- `spec.local.router.inf_token-management`: 从 HMAC-SHA256 升级到 JWT，增加 Token 刷新机制
- `spec.local.vault.app_ingest`: 增加认证要求，所有摄入接口需要验证 Token

## Impact

**Affected Code**:
- `router/app/auth/`: 重构登录和 Token 生成逻辑，从 HMAC 升级到 JWT
- `router/app/shared/auth_middleware.py`: 增强认证中间件，支持 JWT 验证和 Session 查询
- `router/app/shared/redis.py`: 增加 Session 管理方法
- `vault/src/hemory_vault/ingest/api.py`: 集成认证中间件
- `app/Hemory/Presentation/Views/LoginView.swift`: 新增 Apple ID 登录界面
- `app/Hemory/Data/Services/AuthService.swift`: 新增认证服务，管理 Token 和 Session

**APIs**:
- `POST /api/v1/auth/apple-login`: 增强返回 JWT Token 和 Session 信息
- `POST /api/v1/auth/refresh-token`: 新增 Token 刷新接口
- `GET /api/v1/auth/session`: 新增查询当前 Session 接口
- `DELETE /api/v1/auth/logout`: 新增登出接口，清理 Session
- `POST /vault/ingest/*`: 所有摄入接口增加 `Authorization: Bearer <token>` 认证

**Dependencies**:
- router: 增加 `PyJWT` 依赖
- iosapp: 使用 `AuthenticationServices` 框架实现 Sign in with Apple

**Systems**:
- Redis: Session 数据结构变更，增加 `session:<session_id>` 键存储用户会话信息
- Keychain: iosapp 存储 Token 和 refresh_token
