## 1. Router — 绑定存储基础设施

- [x] 1.1 新建 `router/app/shared/binding_store.py`：SQLite 初始化、建表、CRUD 操作（create_binding, get_binding, list_bindings）
- [x] 1.2 在 `RedisService` 中新增绑定相关方法：`store_user_vault_binding`、`get_user_vault_binding`、`delete_user_vault_binding`（无 TTL）
- [x] 1.3 新建 `router/app/vault/binding_service.py`：双写逻辑（先 SQLite 再 Redis）、启动恢复逻辑（从 SQLite 加载到 Redis）
- [x] 1.4 在 Router `main.py` 的 lifespan 中调用启动恢复逻辑，确保 SQLite 数据恢复到 Redis
- [x] 1.5 在 `router/app/shared/config.py` 中新增 `binding_db_path` 配置项（默认 `./data/bindings.db`）

## 2. Router — 绑定 API 和路由逻辑

- [x] 2.1 新建 `router/app/vault/binding_api.py`：`POST /api/v1/vault/bind`（扫码绑定 + SaaS 绑定）
- [x] 2.2 在 `binding_api.py` 中实现 claim_token 回调验证逻辑：通过 vault registry 查找 endpoint → 调用 Vault `/claim/verify`
- [x] 2.3 新建 `GET /api/v1/vault/binding` 查询当前用户绑定状态
- [x] 2.4 新建绑定相关 Pydantic models（`VaultBindRequest`、`VaultBindResponse`、`VaultBindingStatusResponse`）
- [x] 2.5 在 `main.py` 中注册 binding_api 路由
- [x] 2.6 将 `get_preferred_vault_url()` 重构为 `get_vault_url_for_user(user_id)`：先查 binding → 再查 vault registry → fallback
- [x] 2.7 修改 `auth/api.py` 的 `apple_login` 和 `refresh_token`：调用 `get_vault_url_for_user`，响应中新增 `bound` 字段
- [x] 2.8 修改 `TokenResponse` model：新增 `bound: bool` 可选字段
- [x] 2.9 修改 `VaultEndpointListResponse` model：新增 `bound: bool` 字段
- [x] 2.10 修改 `GET /auth/session/vault-endpoint`：根据用户绑定关系查找对应 vault 的 endpoints

## 3. Vault — Claim 机制

- [x] 3.1 在 `vault/src/hemory_vault/config.py` 的 `VaultConfig` 中新增 `admin_password` 配置项（`HEMORY_VAULT_ADMIN_PASSWORD`）
- [x] 3.2 新建 `vault/src/hemory_vault/admin/claim_store.py`：内存 claim token 存储（dict + TTL 清理 + 最大 10 个限制）
- [x] 3.3 新建 `vault/src/hemory_vault/admin/api.py`：`POST /claim/generate`（HTTP Basic Auth + 生成 claim token）和 `POST /claim/verify`（X-Service-Token 认证 + 验证并销毁 token）
- [x] 3.4 新建 `vault/src/hemory_vault/admin/admin_page.py`：`GET /` 管理页面（HTTP Basic Auth + 单文件 HTML 响应，含内联 JS 生成 QR 码）
- [x] 3.5 在 Vault 的 `create_app()` 中注册 claim API 路由和管理页路由
- [x] 3.6 编写管理页 HTML：显示 vault 名称、"生成连接码"按钮、QR 码展示区、倒计时（使用 qrcode.js CDN）

## 4. iOS App — Vault 设置向导

- [x] 4.1 新建 `VaultBindingService.swift`：封装 `POST /api/v1/vault/bind` 和 `GET /api/v1/vault/binding` 网络请求
- [x] 4.2 新建 `VaultSetupWizardView.swift`：向导主视图，包含选择页（自部署 / SaaS）
- [x] 4.3 在向导中实现扫码页面：AVCaptureSession 相机取景框 + QR 码识别 + 解析 `hemory://claim` deeplink
- [x] 4.4 实现绑定结果处理：成功动画 + 错误提示（Vault 离线 / QR 过期 / 已绑定）+ 重试
- [x] 4.5 修改 `AuthManager.swift`：登录成功后解析 `bound` 字段，未绑定时触发向导展示
- [x] 4.6 修改 `TokenResponse` Swift model：新增 `bound: Bool?` 可选字段
- [x] 4.7 修改 App 主导航逻辑：未绑定时展示全屏 modal 向导，绑定完成后进入主界面
- [x] 4.8 修改 `WatchConnectivityService.syncTokensToWatch`：同步时传递 `bound` 状态

## 5. Watch App — 绑定检查

- [x] 5.1 修改 `WatchAuthManager.swift`：新增 `isBound` 状态属性，从 token 同步和登录响应中解析 `bound` 字段
- [x] 5.2 修改 `WatchTokenResponse` model：新增 `bound: Bool?` 可选字段
- [x] 5.3 修改 `handleTokenSync`：解析并保存 `bound` 状态
- [x] 5.4 新建未绑定提示卡片 UI：在 `WatchMainView` 中条件展示"请先在 iPhone 上完成首次设置"提示
- [x] 5.5 修改 `VaultUploader`：未绑定时暂停上传队列，绑定完成后自动恢复

## 6. 测试

- [x] 6.1 Router 单元测试：binding_store SQLite CRUD 操作
- [x] 6.2 Router 单元测试：RedisService 绑定方法
- [x] 6.3 Router 集成测试：`POST /api/v1/vault/bind` 各场景（成功、vault 离线、token 无效、已绑定）
- [x] 6.4 Router 集成测试：`GET /api/v1/vault/binding` 已绑定/未绑定
- [x] 6.5 Router 集成测试：登录/刷新响应中 `bound` 字段和 `vault_endpoint` 路由正确性
- [x] 6.6 Vault 单元测试：claim_store token 生成、验证、过期清理、最大数量限制
- [x] 6.7 Vault 集成测试：`POST /claim/generate` 和 `POST /claim/verify` 各场景
