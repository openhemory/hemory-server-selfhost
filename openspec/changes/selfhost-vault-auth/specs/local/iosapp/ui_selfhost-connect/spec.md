# spec.local.iosapp.ui_selfhost-connect

> iOS App 自托管连接：QR 双地址扫码、密码登录、LAN 优先探测、ConnectionMode 持久化、Watch 同步

## ADDED Requirements

### Requirement: 连接模式数据模型
iOS App SHALL 定义 ConnectionMode 枚举，区分 cloud 和 selfhost 两种连接模式。

#### Scenario: ConnectionMode 定义
- **WHEN** App 需要判断当前连接模式
- **THEN** App MUST 支持 `ConnectionMode.cloud`（Apple ID → Router → Vault）和 `ConnectionMode.selfhost`（密码 → Vault 直连）
- **THEN** ConnectionMode MUST 持久化到 UserDefaults
- **THEN** selfhost 模式下 MUST 同时持久化以下到 Keychain：
  - `selfHostVaultURL`（实际使用的 URL，即登录成功时的 URL）
  - `selfHostLanURL`（LAN 局域网地址，可选）
  - `selfHostTunnelURL`（互联网隧道地址，可选）

### Requirement: 登录页 selfhost 为主入口
AuthView SHALL 将自托管连接作为主要入口（当前阶段），Apple 登录暂时隐藏。

#### Scenario: AuthView 布局
- **WHEN** 用户在 AuthView 登录页
- **THEN** 主按钮 MUST 为"连接自托管服务器"（蓝紫渐变样式），点击进入 SelfHostLoginView
- **THEN** Apple ID 登录暂时隐藏（后续恢复）
- **THEN** 标语仅显示英文，功能特性列表隐藏

### Requirement: QR 扫码 — 双地址解析
SelfHostScanView SHALL 解析包含双地址的 QR payload。

#### Scenario: 双地址 QR 格式
- **WHEN** 用户扫码
- **THEN** App MUST 解析 QR payload JSON：
  ```json
  {
    "lan_url": "http://192.168.1.100:8034",
    "tunnel_url": "https://xxx.example.com",
    "vault_name": "...",
    "mode": "selfhost"
  }
  ```
- **THEN** `lan_url` 和 `tunnel_url` 可各自为空字符串或缺失
- **THEN** 解析成功后 MUST 跳转到 SelfHostLoginView，预填两个地址

#### Scenario: 向后兼容旧格式
- **WHEN** QR 仍为旧格式 `{"vault_url": "..."}`
- **THEN** App MUST 将 `vault_url` 作为 Tunnel URL 处理

### Requirement: Selfhost 登录表单 — 双地址 + 扫码优先
SelfHostLoginView SHALL 支持 LAN 和 Tunnel 双地址输入，扫码按钮置于顶部醒目位置。

#### Scenario: 登录表单布局
- **THEN** 顶部 MUST 显示扫码按钮（醒目样式 + "或" 分割线）
- **THEN** 表单 MUST 包含：LAN 地址、互联网地址（Tunnel）、密码
- **THEN** 用户名固定为 `admin`（不显示输入框）
- **THEN** 如果通过扫码进入，两个地址 MUST 预填

#### Scenario: LAN 优先探测登录
- **WHEN** 用户点击登录
- **WHEN** LAN 地址不为空
- **THEN** App MUST 先对 LAN 地址执行 `GET /health`（超时 3 秒）
- **WHEN** LAN 健康检查成功
- **THEN** App MUST 使用 LAN 地址登录
- **WHEN** LAN 健康检查失败且 Tunnel 地址不为空
- **THEN** App MUST 回退到 Tunnel 地址登录
- **WHEN** 仅有一个地址
- **THEN** App MUST 直接使用该地址登录

#### Scenario: 登录成功
- **WHEN** `POST {url}/auth/login` 返回 HTTP 200
- **THEN** App MUST 将 access_token、refresh_token 存入 Keychain
- **THEN** App MUST 分别保存 `selfHostVaultURL`（登录使用的 URL）、`selfHostLanURL`、`selfHostTunnelURL`
- **THEN** App MUST 通过 `autoBindUser(serverUserId)` 绑定用户目录
- **THEN** App MUST 调用 `WatchConnectivityService.syncTokensToWatch()` 同步到 Watch

#### Scenario: 登录失败
- **WHEN** HTTP 401 → 显示"密码错误"
- **WHEN** HTTP 503 + `SETUP_REQUIRED` → 显示"请先在浏览器中完成设置"
- **WHEN** HTTP 429 → 显示"请求过于频繁"

### Requirement: VaultSetupWizardView 适配
VaultSetupWizardView SHALL 将扫码作为醒目入口，云服务选项暂时隐藏。

#### Scenario: 向导布局
- **THEN** 扫码按钮 MUST 使用渐变描边 + 阴影样式
- **THEN** 云服务选项暂时隐藏

### Requirement: Selfhost 模式下 Vault URL 解析
selfhost 模式下 SHALL 直接使用保存的 Vault URL，跳过 endpoint discovery。

#### Scenario: resolveVaultURL 在 selfhost 模式下直接返回
- **WHEN** `connectionMode == .selfhost`
- **THEN** MUST 直接返回 Keychain 中的 `selfHostVaultURL`
- **THEN** MUST NOT 进行 Router 端点查询或 LAN 探测

### Requirement: Selfhost 模式下 Token 刷新
selfhost 模式下 SHALL 将 refresh 请求发送到 Vault。

#### Scenario: refresh token 续期
- **WHEN** `connectionMode == .selfhost`
- **THEN** MUST 调用 `POST {selfHostVaultURL}/auth/refresh`
- **THEN** 续期成功后 MUST 同步新 token 到 Watch App
- **WHEN** refresh 失败
- **THEN** MUST 跳转到 selfhost 登录表单（Vault 地址自动回填）

### Requirement: Selfhost 模式下登出
selfhost 模式下 SHALL 仅清除本地 token，不调用 Router 登出。

#### Scenario: selfhost 模式登出
- **THEN** 清空 access_token、refresh_token、user_data
- **THEN** 保留 `selfHostVaultURL` 和 `ConnectionMode`（便于重新登录）
- **THEN** MUST NOT 调用 Router `/auth/logout`
