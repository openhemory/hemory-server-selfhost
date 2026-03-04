# spec.local.vault.inf_claim-mechanism (delta)

> Admin 页面扩展：多步骤设置向导、双地址 QR 码、LAN URL 输入、网络配置

## ADDED Requirements

### Requirement: 多步骤设置向导
Vault 在 selfhost 模式且未初始化时 SHALL 在 `/admin` 展示多步骤设置向导。

#### Scenario: 向导步骤
- **WHEN** `auth_mode=selfhost` 且 `.admin.json` 不存在
- **WHEN** 用户访问 `/admin`
- **THEN** Vault MUST NOT 要求 HTTP Basic Auth
- **THEN** Vault MUST 渲染多步骤向导：
  1. **部署模式**：选择 selfhost / cloud
  2. **密码设置**：密码 + 确认密码（≥ 8 字符）
  3. **LLM 配置**：API Key、Model、Provider
  4. **代理设置**：HTTP/HTTPS 代理地址
- **THEN** 所有配置 MUST 持久化到 `.vault_setup.json`

#### Scenario: 初始化完成后恢复正常 admin 页面
- **WHEN** `.admin.json` 已创建
- **THEN** Vault MUST 要求 HTTP Basic Auth（用户名 `admin`）
- **THEN** Vault MUST 显示正常 admin 管理页面（QR 码、网络设置、Worker 状态）

### Requirement: 双地址连接 QR 码
Admin 页面 SHALL 生成包含 LAN 和 Tunnel 双地址的 QR 码。

#### Scenario: QR 码生成
- **WHEN** `auth_mode=selfhost` 且 admin 已初始化
- **THEN** QR 码 payload MUST 为：
  ```json
  {
    "lan_url": "http://192.168.1.100:8034",
    "tunnel_url": "https://xxx.example.com",
    "vault_name": "...",
    "mode": "selfhost"
  }
  ```
- **THEN** `lan_url` 来自管理员配置的 LAN 地址
- **THEN** `tunnel_url` 来自管理员配置的 Tunnel 地址
- **THEN** 任一地址可为空字符串
- **THEN** QR 码 MUST 不包含 claim_token

### Requirement: LAN 地址配置
Admin 页面 SHALL 提供 LAN 地址输入框，格式为完整 URL。

#### Scenario: LAN 地址输入
- **THEN** 输入框标签 MUST 为 "LAN URL"
- **THEN** 格式 MUST 为 `http://ip:port`（如 `http://192.168.1.100:8034`）
- **THEN** 保存时 MUST 验证格式正确
- **THEN** 页面 MUST 显示自动检测到的 LAN IP 作为参考

#### Scenario: `/admin/network` API
- **WHEN** 调用 `GET /admin/network`
- **THEN** 返回 MUST 包含：
  - `lan_url`：管理员配置的 LAN URL
  - `tunnel_url`：当前 Tunnel 地址
  - `detected_lan_url`：自动检测的 LAN IP（`http://{ip}:{port}` 格式）
  - `port`：Vault 端口
  - `vault_name`：名称

## MODIFIED Requirements

### Requirement: 管理页密码认证
selfhost 模式下 Basic Auth 使用 `.admin.json` 密码，cloud 模式使用环境变量。

#### Scenario: selfhost 模式
- **THEN** 用户名 MUST 为 `admin`
- **THEN** 密码 MUST 与 `.admin.json` 中的 `password_hash` 比对（bcrypt verify）
- **THEN** MUST NOT 依赖 `HEMORY_VAULT_ADMIN_PASSWORD` 环境变量

#### Scenario: cloud 模式不变
- **THEN** 继续使用 `HEMORY_VAULT_ADMIN_PASSWORD` 环境变量
