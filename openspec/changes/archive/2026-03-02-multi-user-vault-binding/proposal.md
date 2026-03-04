## Why

当前所有用户共享同一个 Vault 实例（Router 取第一个注册的 vault），无法支持多用户各自绑定不同的自部署 Vault 或 SaaS Vault。需要建立用户与 Vault 之间的永久映射关系，让每个用户在首次登录时通过向导选择自己的 Vault，后续登录自动路由到对应的 Vault 服务器。

## What Changes

- **新增 Vault Claim 机制**：Vault 提供密码保护的管理页面，可生成一次性 QR 码供用户扫码绑定
- **新增 Router 用户-Vault 绑定存储**：Router 持久化存储 user_id → vault_id 的映射关系（Redis + SQLite 双写）
- **新增 Router 绑定 API**：提供绑定、查询接口，支持扫码绑定自部署 Vault 和 SaaS 自动分配
- **新增 iOS 首次设置向导**：Apple Sign-In 后检测绑定状态，未绑定时引导用户扫码连接 Vault 或选择 SaaS
- **新增 Watch 绑定检查提示**：Watch 登录时若未绑定，提示用户先在 iPhone 上完成首次设置
- **BREAKING** 修改 Vault endpoint 路由逻辑：从"取第一个注册的 vault"改为"根据用户绑定关系路由"
- **修改登录/刷新响应**：新增 `bound` 字段标识用户是否已完成 Vault 绑定

## Capabilities

### New Capabilities
- `local/vault/inf_claim-mechanism`: Vault 管理页面（密码保护）+ 一次性 QR 码生成 + claim token 验证 API
- `local/router/inf_user-vault-binding`: Router 端用户-Vault 绑定的持久化存储（Redis + SQLite）和绑定/查询 API
- `local/iosapp/ui_vault-setup-wizard`: iOS 首次登录向导，扫码连接自部署 Vault 或选择 SaaS 自动分配
- `local/watchapp/ui_binding-check`: Watch 登录时检查绑定状态，未绑定时显示提示引导到 iPhone 完成设置

### Modified Capabilities
- `domain/auth/vault-endpoint-discovery`: endpoint 路由从全局单 Vault 改为按用户绑定关系查找对应 Vault，登录/刷新响应新增 `bound` 字段
- `domain/auth/apple-id-login`: 登录响应新增 `bound` 布尔字段，未绑定时 `vault_endpoint` 返回 fallback 值

## Impact

- **Router**：新增 `binding_store.py`（SQLite 持久化）、绑定 API 路由；修改 `get_preferred_vault_url()` 为用户感知路由；修改 auth API 响应格式
- **Vault**：新增管理页面（Jinja2/静态 HTML）、`/claim/generate` 和 `/claim/verify` API；新增 `HEMORY_VAULT_ADMIN_PASSWORD` 配置项
- **iOS App**：新增 `VaultSetupWizardView`、`VaultBindingService`；修改 `AuthManager` 登录后检查绑定状态
- **Watch App**：修改登录流程增加绑定状态检查，新增未绑定提示 UI
- **API 兼容性**：登录/刷新响应新增 `bound` 字段（可选，旧客户端忽略），`vault_endpoint` 语义从"全局首选"变为"用户绑定的 vault"
- **数据持久化**：Router 新增 SQLite 文件存储绑定关系，需考虑备份和迁移
