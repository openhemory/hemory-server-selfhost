## Why

当前 Hemory 的认证体系完全依赖 Router 作为唯一的身份签发中心：

1. **iOS App** 必须通过 Router 的 Apple ID 登录接口获取 JWT
2. **Vault** 必须从 Router JWKS 端点获取公钥来验证 JWT
3. **Vault Endpoint Discovery** 必须通过 Router 查询绑定的 Vault 地址

这对云部署场景是合理的，但对 self-host 用户来说存在根本障碍：

- **隐私敏感用户**不希望任何数据经过第三方服务器（包括认证请求）
- **局域网部署**可能完全无公网访问，Router 不可达
- **技术用户**希望用自己的账号体系（不依赖 Apple ID）
- **开发/测试**场景需要快速搭建独立环境

当前虽然 Vault 有 `jwt_auth_enabled=false` 配置，但这只是关闭认证，不是"自带认证"——生产环境裸跑无认证是不可接受的。

本 change 引入 **双模认证架构**：Vault 具备自签 JWT 的能力，iOS App 支持直连 Vault 登录，两种模式共存互不影响。

## What Changes

### 核心设计：`auth_mode` 双模切换

引入配置项 `HEMORY_VAULT_AUTH_MODE`，两种模式：

| 模式 | 认证签发者 | iOS 登录方式 | 适用场景 |
|------|-----------|------------|---------|
| `cloud`（默认） | Router | Apple ID → Router → JWT | 云部署，当前行为不变 |
| `selfhost` | Vault 自身 | 用户名密码 → Vault → JWT | Self-host / 局域网 |

**关键设计原则**：JWT middleware 层不变，只改变 key 来源和 issuer。现有的 `verify_jwt_token` 中间件、`AuthInfo` 结构、`user_id` 体系全部复用。

### 1. Vault 侧：Self-host 认证模块

#### 1.1 RSA 密钥对管理

Self-host 模式下，Vault 首次启动时自动生成 RSA-2048 密钥对，持久化到 `{vault_data_path}/.keys/`：

```
vault_data_path/
└── .keys/
    ├── private.pem    ← RSA 私钥（签发 JWT）
    └── public.pem     ← RSA 公钥（验证 JWT）
```

密钥文件权限 `0600`，仅 vault 进程可读。

#### 1.2 本地认证 API

Vault 在 selfhost 模式下挂载 `/auth/` 路由组：

| 端点 | 功能 |
|------|------|
| `POST /auth/login` | 用户名 + 密码 → 签发 JWT access_token + refresh_token |
| `POST /auth/refresh` | refresh_token → 新 access_token + 新 refresh_token（rotation） |
| `GET /auth/.well-known/jwks.json` | 本地 JWKS 端点（公钥，供 Worker 验证） |
| `GET /auth/me` | 验证当前 token，返回用户信息 |

**JWT 签发规格**（与 Router 保持对称）：

```python
{
    "sub": user_id,          # 用户 ID（SHA-256(username) 前 16 位 hex）
    "iss": "hemory-vault",   # issuer 区分于 Router 的 "hemory-router"
    "aud": "hemory",         # audience 保持一致
    "exp": now + 900,        # 15 分钟
    "iat": now,
    "kid": key_id,           # 密钥 ID
}
```

**Refresh Token**：`hvt_` 前缀 + 64 位随机字符（区分于 Router 的 `hrt_` 前缀），SHA-256 hash 存 JSON 文件。90 天有效，支持 rotation。

#### 1.3 用户存储

**单用户模式**：selfhost 暂时只支持一个 admin 用户，不需要多用户管理。

轻量 JSON 文件存储，位于 `{vault_data_path}/.admin.json`：

```json
{
    "user_id": "a1b2c3d4e5f6g7h8",
    "username": "admin",
    "password_hash": "$2b$12$...",
    "created_at": "2026-03-03T10:00:00Z"
}
```

Refresh token 存储于 `{vault_data_path}/.refresh_tokens.json`（SHA-256 hash → 过期时间映射）。

#### 1.4 账号创建流程

**首次启动 Web 引导**：

1. Vault 以 `selfhost` 模式启动后，检测 `.admin.json` 是否存在
2. 不存在 → 进入"未初始化"状态，所有业务 API 返回 `503 Setup Required`
3. 访问 `/admin` → 不要求 Basic Auth（因为还没有密码），显示 **初始化设置页面**：
   - 输入密码（≥ 8 位，显示强度提示）
   - 确认密码
   - 提交 → `POST /auth/setup` → bcrypt hash 存储 → 创建 admin 用户
   - 用户名固定为 `admin`，`user_id` = SHA-256("admin") 前 16 位 hex
4. 创建完成后，`/admin` 恢复为 Basic Auth 保护（复用同一密码）

**iOS App 连接流程**：

admin 页面生成连接 QR 码（与现有 claim 机制类似，但 payload 更简单）：

```json
{
    "vault_url": "http://192.168.1.100:8034",
    "vault_name": "我的 Vault",
    "mode": "selfhost"
}
```

QR 码仅传递地址信息（无 claim token，因为只有一个 admin 用户），App 扫码后：

1. 自动填充 Vault 地址
2. 显示登录表单：用户名（预填 `admin`） + 密码
3. 调用 `POST {vault_url}/auth/login` → 获取 JWT

**重新登录（token 过期或新设备）**：

同样的登录表单，用户输入 Vault 地址 + admin 密码即可，不需要重新扫码：

1. App 检测到 refresh_token 过期（或新设备首次打开）
2. 选择"连接自托管服务器" → 显示登录表单：
   - Vault 地址（自动回填上次保存的地址）
   - 密码
3. 调用 `POST {vault_url}/auth/login` → 获取新 JWT + refresh_token
4. 同一个 user_id，数据延续

**iOS 登录页 selfhost 分支**：

```
"连接自托管服务器"
  ├── 首次连接：扫描 QR 码 → 自动填充地址 → 输入密码 → 登录
  └── 重新登录：地址已记住 → 输入密码 → 登录
```

#### 1.4 JWTVerifier 改造

关键改动点：`jwt_verifier.py` 的 `JWTVerifier` 支持双 key source：

```python
# cloud 模式：从 Router JWKS 远程获取（当前行为）
init_jwt_verifier(router_jwks_url="https://hemory.net/.../jwks.json")

# selfhost 模式：从本地文件加载
init_jwt_verifier_local(public_key_path=".keys/public.pem")
```

`verify_token()` 方法中：
- `cloud` 模式：`issuer="hemory-router"`（不变）
- `selfhost` 模式：`issuer="hemory-vault"`

**auth_middleware.py 不需要任何改动**——它只调用 `get_jwt_verifier().verify_token(token)` 并提取 `sub`，不关心 key 来源。

#### 1.5 自动行为联动

`selfhost` 模式自动触发：

| 配置项 | 自动值 | 原因 |
|--------|--------|------|
| `registration_enabled` | `false` | 不需要向 Router 注册 |
| `session_validate_enabled` | `false` | 无 Router 可回调 |
| `router_jwks_url` | 忽略 | 使用本地密钥 |

### 2. iOS App 侧：QR 扫码连接

#### 2.1 ConnectionMode

```swift
enum ConnectionMode: String, Codable {
    case cloud     // Apple ID → Router → JWT → Vault
    case selfhost  // QR 扫码 → Vault claim → JWT → Vault
}
```

持久化到 Keychain，随用户选择切换。

#### 2.2 登录界面改造

登录页面增加模式切换入口：

- **默认**：Apple ID 登录（当前 UI 不变）
- **底部按钮**："连接自托管服务器" → 展示两个子入口：
  - **首次连接**：打开相机扫描 QR 码 → 自动填充地址 → 输入密码 → 登录
  - **重新登录**：输入 Vault 地址 + 密码 → login → 登录

**首次连接旅程**：
```
用户
  ├── 在另一台设备（电脑/平板）访问 /admin
  ├── 设置 admin 密码（首次）
  ├── 屏幕显示连接 QR 码
  │
  ├── iPhone 打开 App → "连接自托管服务器" → 扫描 QR 码
  ├── QR 自动填充 Vault 地址
  ├── 输入 admin 密码
  ├── App → POST /auth/login → 获取 JWT
  └── 登录成功，进入主界面
```

**重新登录旅程**（token 过期或新设备）：
```
用户
  ├── 点击"连接自托管服务器"
  ├── 选择"重新登录"
  ├── Vault 地址已自动回填
  ├── 输入密码
  ├── App → POST /auth/login
  └── 恢复原账号，数据延续
```

#### 2.3 AuthManager 改造

核心变化：根据 `ConnectionMode` 切换 API 端点：

| 操作 | Cloud 模式 | Self-host 模式 |
|------|-----------|---------------|
| 首次登录 | `POST router/auth/apple-login` | QR 扫码填地址 → `POST vault/auth/login`（密码） |
| 重新登录 | Apple ID 自动恢复 | `POST vault/auth/login`（密码） |
| Token 刷新 | `POST router/auth/refresh` | `POST vault/auth/refresh` |
| 登出 | `DELETE router/auth/logout` | 清除本地 token |
| Vault 地址发现 | Router endpoint API → LAN 探测 | QR 码中的固定 URL / 手动输入 |
| Vault URL 解析 | `resolveVaultURL()` 完整流程 | 直接返回固定 URL |

**self-host 模式简化**：
- 不需要 endpoint discovery（URL 来自 QR 码或手动输入，固定）
- 不需要 LAN vs tunnel 探测（直连）
- 不需要 Apple ID credential
- Token 正常时自动续期，过期后用密码重新登录

#### 2.4 EnvironmentConfig 改造

```swift
final class EnvironmentConfig {
    var connectionMode: ConnectionMode {
        // 从 Keychain/UserDefaults 读取
    }

    var authEndpoint: String {
        switch connectionMode {
        case .cloud:
            return "https://hemory.net"  // Router
        case .selfhost:
            return selfHostVaultURL      // QR 码中的 Vault URL
        }
    }

    var vaultEndpoint: String {
        switch connectionMode {
        case .cloud:
            return resolvedVaultURL      // 动态解析
        case .selfhost:
            return selfHostVaultURL      // 同一地址（auth + data 同一入口）
        }
    }
}
```

### 3. Worker 侧：无改动

Worker 与 Vault 的通信通过 `ingest_secret`（shared secret），不受 auth_mode 影响。Worker 不需要感知认证模式的切换。

### 4. 安全设计

| 风险点 | 缓解策略 |
|--------|---------|
| Self-host JWT 密钥泄露 | 文件权限 0600 + 密钥不入 git + 启动时校验权限 |
| 弱管理员密码 | 设置页面强制 ≥ 8 位，bcrypt cost=12 |
| HTTP 明文传输（局域网） | 文档强烈建议 HTTPS，但不强制（用户局域网场景） |
| Refresh token 重用攻击 | rotation + 重用检测（与 Router 相同策略） |
| 暴力破解 admin 密码 | 登录接口限速（5 次/分钟/IP） |
| 未初始化状态下 admin 页面暴露 | 初始化设置页面仅在 `.admin.json` 不存在时显示，设置完成后永久消失 |

### 5. 配置示例

**Cloud 模式**（默认，无需额外配置）：
```bash
# 所有默认值即可
HEMORY_VAULT_JWT_AUTH_ENABLED=true
# HEMORY_VAULT_AUTH_MODE=cloud  (默认)
```

**Self-host 模式**：
```bash
HEMORY_VAULT_AUTH_MODE=selfhost
HEMORY_VAULT_INGEST_SECRET=your-worker-secret
# 管理员密码通过 /admin 首次访问时设置（Web 引导）
# registration_enabled / session_validate_enabled 自动设为 false
```

### 6. 端到端部署流程

```
1. docker compose up                    ← Vault 启动（selfhost 模式）
2. 浏览器访问 http://vault:8034/admin   ← 首次设置 admin 密码
3. admin 页面显示连接 QR 码             ← 含 Vault 地址
4. iOS App → 连接自托管服务器 → 扫码    ← 自动填充地址
5. 输入 admin 密码 → 登录               ← 完成连接
6. 开始使用                             ← 所有数据本地存储
```

## Capabilities

### New Capabilities
- `local/vault/inf_selfhost-auth`: Vault 自签 JWT 认证 — RSA 密钥对管理、本地 login/refresh/jwks 端点、单 admin 用户 JSON 存储、首次启动 Web 引导设置
- `local/iosapp/ui_selfhost-connect`: iOS 自托管连接 — QR 扫码获取地址、密码登录、self-host 模式下的 token 管理

### Modified Capabilities
- `spec.local.vault.shared.jwt_verifier`: 支持双 key source（远程 JWKS / 本地 PEM），issuer 参数化
- `spec.local.vault.admin`: selfhost 模式下增加初始化设置页面、连接 QR 码格式扩展
- `spec.local.iosapp.data.auth_manager`: ConnectionMode 双模，API 端点动态路由
- `spec.local.iosapp.core.environment_config`: authEndpoint / vaultEndpoint 根据连接模式动态返回

## Impact

**新增代码**：
- `vault/src/hemory_vault/auth/` — 新子域
  - `keypair.py`: RSA 密钥对生成/加载/持久化（~80 行）
  - `api.py`: `/auth/setup`、`/auth/login`、`/auth/refresh`、`/auth/.well-known/jwks.json` 端点（~200 行）
  - `admin_store.py`: 单 admin 用户 JSON 存储 + bcrypt 密码验证（~80 行）
  - `token_service.py`: JWT 签发 + refresh token 管理（~150 行）
- `app/Hemory/Presentation/Views/SelfHostScanView.swift` — QR 扫码获取地址 UI（~100 行）
- `app/Hemory/Presentation/Views/SelfHostLoginView.swift` — 密码登录表单（~80 行）

**修改代码**：
- `vault/src/hemory_vault/config.py`: 新增 `auth_mode` 配置项
- `vault/src/hemory_vault/shared/jwt_verifier.py`: 新增 `init_jwt_verifier_local()`，`verify_token()` 支持可配置 issuer
- `vault/src/hemory_vault/admin/admin_page.py`: selfhost 模式下增加初始化设置页面、QR 码改用 selfhost payload 格式
- `vault/src/hemory_vault/main.py`（或启动入口）: 根据 auth_mode 初始化认证模块 + 挂载 `/auth/` 路由
- `app/Hemory/Data/Services/AuthManager.swift`: 新增 `ConnectionMode`，登录/刷新/vault 地址逻辑分流
- `app/Hemory/Core/Config/EnvironmentConfig.swift`: `authEndpoint` / `vaultEndpoint` 根据连接模式动态返回
- `app/Hemory/Presentation/Views/AuthView.swift`: 增加"连接自托管服务器"入口

**不改动的代码**：
- `vault/src/hemory_vault/shared/auth_middleware.py` — `verify_jwt_token()` 完全不变
- `vault/src/hemory_vault/ingest/auth.py` — dual auth 逻辑不变
- Worker 侧所有代码 — ingest_secret 机制不变
- Router 侧所有代码 — cloud 模式完全不变

## Risks

1. **用户体系割裂**：cloud 模式的 user_id 基于 Apple User ID hash，selfhost 模式基于 username hash，同一个人在两种模式下 user_id 不同，数据不互通。这是**有意设计**——self-host 用户的数据应完全独立于云端。
2. **密钥管理责任转移**：self-host 用户需要自行保管 `.keys/` 目录。密钥丢失 = 所有已签发 token 失效（但数据不丢失，重新生成密钥并重新登录即可）。
3. **iOS App 复杂度增加**：登录流程分叉，需要充分测试两种模式的切换和状态清理。
4. **Watch App 同步**：self-host 模式下 Watch App 的 token 同步逻辑需要适配（同步 vault URL 而非 router endpoint）。
