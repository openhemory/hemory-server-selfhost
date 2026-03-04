## Context

当前 Hemory 认证架构是 **Router 中心化**模型：

```
iOS App → Router (Apple ID → JWT) → Vault (验证 JWT via Router JWKS)
```

Router 是唯一的身份签发者，Vault 通过 JWKS 端点获取 Router 公钥来验证 JWT。这对云部署是合理的，但 self-host 场景需要 Vault 独立运行，不依赖 Router。

现有代码中的关键耦合点：
- `jwt_verifier.py`：硬编码从 Router JWKS URL 获取公钥，硬编码 `issuer="hemory-router"`
- `AuthManager.swift`：所有 auth 请求硬编码发往 Router
- `config.py`：已有 `jwt_auth_enabled` 开关，但关闭后是"无认证"而非"自带认证"

## Goals / Non-Goals

**Goals:**
- Vault 在 selfhost 模式下能独立签发和验证 JWT，完全不访问 Router
- iOS App 支持 QR 扫码获取 Vault 地址（LAN + Tunnel 双地址）+ 密码登录
- 两种模式（cloud / selfhost）共存，互不影响
- 现有 JWT middleware（`auth_middleware.py`）零改动
- 单 admin 用户，多步骤 Web 设置向导
- Watch App 完整适配 selfhost（token 同步、录音用户隔离、双向退出）
- 用户目录隔离：基于服务端 userId 绑定数据目录

**Non-Goals:**
- 多用户管理（邀请码、用户注册）
- Vault 之间的用户数据迁移（cloud ↔ selfhost）
- HTTPS 证书自动配置

## Decisions

### D1: JWTVerifier 参数化 issuer，而非新建验证器

扩展现有 `JWTVerifier` 类，增加 `expected_issuer` 参数和 `init_jwt_verifier_local()` 方法。验证逻辑相同，只是 key source 和 issuer 不同。`auth_middleware.py` 零改动。

### D2: 单 admin 用户使用 JSON 文件而非 SQLite

`.admin.json` 单文件存储。当前限定单用户，YAGNI 原则。

### D3: Refresh token 存储使用独立 JSON 文件

`.refresh_tokens.json` + `fcntl.flock` 文件锁。selfhost 场景 token 数量极少。

### D4: QR 码传递双地址，不含 claim token

QR payload 为 `{"lan_url", "tunnel_url", "vault_name", "mode": "selfhost"}`。不在 QR 码中放认证信息，更安全。

### D5: ConnectionMode 存 UserDefaults，Vault URL 存 Keychain

模式标志存 UserDefaults（App 启动需快速读取），LAN/Tunnel/Vault URL 存 Keychain。

### D6: selfhost JWT 不含 sid claim

selfhost 无 Router，无需 session 管理。现有 middleware 已处理 `sid` 缺失。

### D7: auth_mode 自动联动配置

`selfhost` 模式自动设 `registration_enabled=false`、`session_validate_enabled=false`。

### D8: 多步骤设置向导 + `.vault_setup.json` 持久化

设置向导分 4 步：部署模式 → 密码 → LLM 配置 → 代理设置。所有配置持久化到 `.vault_setup.json`，Vault 启动时加载。

### D9: 双地址 QR + LAN 优先探测

QR 码同时包含 `lan_url` 和 `tunnel_url`。iOS 登录时先探测 LAN（3 秒超时），失败回退 Tunnel。LAN 地址由管理员在 admin 页面配置（`http://ip:port` 格式），自动检测 LAN IP 作参考。

### D10: 用户目录基于服务端 userId 绑定

无论 selfhost 还是 cloud 登录，都使用服务端返回的 userId（而非 Apple credential.user）调用 `autoBindUser()`。确保目录一致性。

### D11: 双向退出登录同步（WCSession）

iPhone 退出 → 通过 WCSession 发 signOut 到 Watch → Watch 本地退出（不反向通知）。Watch 退出 → 通过 WCSession 发 signOut 到 iPhone → iPhone 本地退出（不反向通知）。防止循环。

### D12: Watch 录音用户隔离

`Recording` 新增 `userId` 字段。未登录时标记 `"unassigned"`。登录时自动停录 + 迁移野录音。显示和上传仅限当前用户 + unassigned。

### D13: selfhost-first 的 UI 策略

当前阶段 AuthView 以自托管为主入口（蓝紫渐变按钮），Apple 登录暂时隐藏。VaultSetupWizardView 扫码按钮醒目化，云服务选项隐藏。Watch 移除独立 Apple Sign-In，改为提示"请在 iPhone 上登录"。

## Risks / Trade-offs

**[Risk] 未初始化状态下 /admin 页面无认证暴露** → 初始化页面仅在 `.admin.json` 不存在时显示，`POST /auth/setup` 在已存在时返回 409。部署文档强调"部署后立即设置密码"。

**[Risk] JSON 文件并发写入** → 复用 `fcntl.flock` 文件锁模式。单用户场景并发概率极低。

**[Risk] selfhost 密钥泄露后无法远程吊销** → 只能重新生成密钥对，所有 token 立即失效。可接受。

**[Risk] 双向退出同步消息丢失** → WCSession 不可达时使用 `transferUserInfo` 队列。极端情况下（Watch 离线且 iPhone 退出），Watch 下次连接时会收到退出通知。

**[Trade-off] user_id 体系割裂** → cloud 基于 Apple User ID hash，selfhost 基于 "admin" hash。有意设计，数据独立。

**[Trade-off] Watch 录音 userId 向后兼容** → 旧录音无 `userId` 字段，解码时默认为 `"unassigned"`。用户可清除数据重新开始。

## Migration Plan

纯新增功能，不影响现有 cloud 模式。

**部署步骤**：
1. 部署新版 Vault → 默认 `auth_mode=cloud`，现有行为不变
2. self-host 用户设 `HEMORY_VAULT_AUTH_MODE=selfhost` → 启动后自动生成密钥对
3. 浏览器访问 `/admin` → 完成多步骤设置向导
4. iOS App 升级 → 扫码连接（双地址），Watch 自动同步

**回滚**：`AUTH_MODE` 改回 `cloud`，重启 Vault。selfhost 相关文件保留但不使用。

## Resolved Questions

1. **Watch App selfhost 适配** → 已完整实现：apiEndpoint 路由、refresh 路径切换、signOut 跳过后端、resolveVaultURL 直接返回、录音用户隔离、双向退出同步。
2. **密码修改流程** → 当前未提供 API，admin 可编辑 `.admin.json` 或后续增加 `POST /auth/change-password`。
