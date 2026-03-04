# spec.local.iosapp.ui_vault-setup-wizard (delta)

> iOS 首次登录向导，扫码连接自部署 Vault 或选择 SaaS 自动分配

## ADDED Requirements

### Requirement: 向导触发条件
iOS App SHALL 在登录后检测绑定状态，未绑定时展示 Vault 设置向导。

#### Scenario: 登录后检测绑定状态
- **WHEN** Apple Sign-In 成功且 Router 返回 `bound: false`
- **THEN** App MUST 展示 Vault 设置向导（全屏 modal，不可跳过）
- **THEN** App MUST NOT 进入主界面直到绑定完成

#### Scenario: 已绑定用户登录
- **WHEN** Apple Sign-In 成功且 Router 返回 `bound: true`
- **THEN** App MUST 直接进入主界面
- **THEN** App MUST NOT 展示向导

#### Scenario: 离线登录
- **WHEN** 用户通过离线模式登录（Router 不可用）
- **THEN** App MUST NOT 展示向导
- **THEN** App MUST 在恢复在线后重新检测绑定状态

### Requirement: 向导第一步 — 选择存储方式
iOS App SHALL 提供两种 Vault 选择方式。

#### Scenario: 选择页面展示
- **WHEN** 向导展示
- **THEN** 页面 MUST 显示两个选项卡片：
  1. "自部署 Vault" — 数据完全自主掌控
  2. "Hemory Cloud" — 开箱即用，自动分配
- **THEN** 每个选项 MUST 包含简短描述文字

#### Scenario: 选择自部署 Vault
- **WHEN** 用户点击"自部署 Vault"
- **THEN** App MUST 导航到扫码页面

#### Scenario: 选择 Hemory Cloud
- **WHEN** 用户点击"Hemory Cloud"
- **THEN** App MUST 调用 `POST /api/v1/vault/bind` with `{"source": "saas"}`
- **THEN** 绑定成功后 MUST 显示成功提示并进入主界面
- **THEN** 绑定失败时 MUST 显示错误信息并允许重试

### Requirement: 向导第二步 — 扫码连接
iOS App SHALL 提供相机扫码功能连接自部署 Vault。

#### Scenario: 扫码页面展示
- **WHEN** 用户选择自部署 Vault
- **THEN** 页面 MUST 显示相机取景框
- **THEN** 页面 MUST 显示提示文字："打开 Vault 管理页面，生成连接二维码后扫描"
- **THEN** 页面 MUST 显示"二维码有效期 5 分钟"提示
- **THEN** 页面 MUST 提供返回按钮回到选择页面

#### Scenario: 相机权限请求
- **WHEN** App 首次打开扫码页面且未授权相机
- **THEN** App MUST 请求相机权限
- **THEN** 用户拒绝时 MUST 显示提示引导到系统设置开启权限

#### Scenario: 扫码成功 — 识别 hemory deeplink
- **WHEN** 相机识别到 `hemory://claim?v={vault_id}&t={claim_token}` 格式的 QR 码
- **THEN** App MUST 解析 `vault_id` 和 `claim_token`
- **THEN** App MUST 调用 `POST /api/v1/vault/bind` with `{"vault_id": "xxx", "claim_token": "yyy", "source": "self_hosted"}`
- **THEN** 调用期间 MUST 显示加载指示器

#### Scenario: 扫码成功 — 非 hemory QR 码
- **WHEN** 相机识别到非 `hemory://claim` 格式的 QR 码
- **THEN** App MUST 忽略该 QR 码
- **THEN** App MUST 继续扫描

#### Scenario: 绑定成功
- **WHEN** `POST /api/v1/vault/bind` 返回 201
- **THEN** App MUST 显示成功动画和 vault_name
- **THEN** App MUST 在 2 秒后自动进入主界面

#### Scenario: 绑定失败 — Vault 离线
- **WHEN** Router 返回 404 VAULT_NOT_FOUND
- **THEN** App MUST 显示错误："Vault 未在线，请确认 Vault 已启动并连接网络"
- **THEN** App MUST 允许用户重新扫码

#### Scenario: 绑定失败 — QR 码过期
- **WHEN** Router 返回 403 INVALID_CLAIM_TOKEN
- **THEN** App MUST 显示错误："二维码已过期，请在 Vault 管理页重新生成"
- **THEN** App MUST 允许用户重新扫码

#### Scenario: 绑定失败 — 已绑定
- **WHEN** Router 返回 409 ALREADY_BOUND
- **THEN** App MUST 显示提示："已绑定 Vault，正在进入主界面"
- **THEN** App MUST 自动进入主界面

### Requirement: VaultBindingService
iOS App SHALL 封装 Vault 绑定相关的网络请求。

#### Scenario: 绑定请求
- **WHEN** 调用 `VaultBindingService.bind(vaultId:claimToken:source:)`
- **THEN** MUST 发送 `POST /api/v1/vault/bind`
- **THEN** 请求 MUST 携带 Bearer JWT（从 AuthManager 获取）
- **THEN** 超时 MUST 为 15 秒

#### Scenario: 查询绑定状态
- **WHEN** 调用 `VaultBindingService.checkBinding()`
- **THEN** MUST 发送 `GET /api/v1/vault/binding`
- **THEN** 请求 MUST 携带 Bearer JWT
- **THEN** 返回 `BindingStatus`（bound: Bool, vaultId: String?, vaultName: String?）
