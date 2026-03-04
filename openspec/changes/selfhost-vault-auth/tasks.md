## 1. Vault: RSA 密钥对管理

- [x] 1.1 创建 `vault/src/hemory_vault/auth/__init__.py` 和 `keypair.py` — RSA-2048 密钥对生成、PEM 持久化、加载、kid 管理
- [x] 1.2 密钥文件权限检查和自动修正（0600）
- [x] 1.3 单元测试：密钥生成、加载、幂等性

## 2. Vault: Admin 用户存储

- [x] 2.1 创建 `admin_store.py` — `.admin.json` 读写、bcrypt 密码 hash/verify、用户存在性检查
- [x] 2.2 创建 `token_service.py` — JWT 签发（RS256）、refresh token 生成（`hvt_` 前缀）、`.refresh_tokens.json` 存储（含文件锁）、过期清理
- [x] 2.3 单元测试：密码验证、token 签发和验证、refresh token rotation、过期清理

## 3. Vault: Selfhost 认证 API

- [x] 3.1 创建 `auth/api.py` — `POST /auth/setup`、`POST /auth/login`、`POST /auth/refresh`、`GET /auth/.well-known/jwks.json`
- [x] 3.2 登录限速中间件（5 次/分钟/IP）
- [x] 3.3 未初始化状态中间件（`.admin.json` 不存在时业务 API 返回 503）
- [x] 3.4 TokenResponse 使用 camelCase 别名（`alias_generator=_to_camel`），与 iOS Router 格式一致
- [x] 3.5 单元测试

## 4. Vault: JWTVerifier 扩展

- [x] 4.1 修改 `jwt_verifier.py` — 新增 `init_jwt_verifier_local()`、参数化 `expected_issuer`
- [x] 4.2 单元测试

## 5. Vault: Config 与启动集成

- [x] 5.1 `config.py` 新增 `auth_mode` 配置项 + `.vault_setup.json` 持久化
- [x] 5.2 selfhost 联动：自动设 `registration_enabled=false`、`session_validate_enabled=false`
- [x] 5.3 启动入口根据 auth_mode 初始化密钥、verifier、挂载 `/auth/` 路由
- [x] 5.4 Admin 页面始终挂载（不依赖 admin_password 环境变量）
- [x] 5.5 Setup guard 放行 `/`、`/health`、`/admin` 等路径

## 6. Vault: Admin 页面 Selfhost 适配

- [x] 6.1 设置向导（多步骤：部署模式 / 密码 / LLM / 代理）
- [x] 6.2 QR 码包含双地址：`lan_url` + `tunnel_url` + `vault_name` + `mode: "selfhost"`
- [x] 6.3 LAN 地址改为完整 URL 输入框（`http://ip:port` 格式）
- [x] 6.4 `/admin/network` API 返回 `lan_url` 和 `detected_lan_url`

## 7. iOS App: ConnectionMode 基础设施

- [x] 7.1 定义 `ConnectionMode` 枚举，UserDefaults 持久化
- [x] 7.2 `KeychainService` 新增 `selfHostVaultURL`、`selfHostLanURL`、`selfHostTunnelURL` 存取
- [x] 7.3 `EnvironmentConfig.apiEndpoint` 根据 ConnectionMode 动态返回

## 8. iOS App: Selfhost 登录 UI

- [x] 8.1 `SelfHostScanView` — 扫码解析双地址 QR payload（`lan_url` + `tunnel_url`）
- [x] 8.2 `SelfHostLoginView` — 双地址输入（LAN + Tunnel）、密码、扫码按钮置顶醒目位置
- [x] 8.3 `AuthView` — 自托管按钮改为主要入口（蓝紫渐变），Apple 登录暂时隐藏
- [x] 8.4 `VaultSetupWizardView` — 扫码按钮醒目化（渐变描边 + 阴影），云服务选项暂时隐藏
- [x] 8.5 登录时优先探测 LAN 健康，失败回退 Tunnel

## 9. iOS App: AuthManager 双模适配

- [x] 9.1 `signInSelfHost(vaultURL:password:lanURL:tunnelURL:)` — 支持双地址
- [x] 9.2 `refreshAccessToken()` 根据 ConnectionMode 选择 endpoint
- [x] 9.3 `resolveVaultURL()` selfhost 模式直接返回
- [x] 9.4 `signOut()` selfhost 跳过 Router logout，保留 vault_url

## 10. iOS App: 用户目录隔离

- [x] 10.1 `signInSelfHost` 补充 `autoBindUser()` + `saveLastAppleUserId()`，基于服务端 userId
- [x] 10.2 `signInWithApple` 改用服务端 userId（而非 Apple credential.user）绑定目录
- [x] 10.3 `SettingsView` 显示真实用户信息（userId、连接模式标签）+ 退出登录按钮

## 11. Watch App 适配

- [x] 11.1 `WatchAuthManager.apiEndpoint` 支持 selfhost（基于同步的 vaultEndpoint 判断模式）
- [x] 11.2 `refreshFromBackend` 路径切换（selfhost: `/auth/refresh`，cloud: `/api/v1/auth/refresh`）
- [x] 11.3 `signOut` selfhost 跳过后端登出，保留 vaultEndpoint
- [x] 11.4 `resolveVaultURL` selfhost 直接返回保存地址
- [x] 11.5 `WatchAuthView` 移除独立 Apple 登录，改为提示"请在 iPhone 上登录"
- [x] 11.6 `AuraSettingsView` 添加退出登录按钮 + 确认弹窗

## 12. Watch App: 录音用户隔离

- [x] 12.1 `Recording` 模型新增 `userId` 字段
- [x] 12.2 录音创建时写入当前 userId，未登录时标记为 `"unassigned"`
- [x] 12.3 `rebuildRecordingGroups` 按用户过滤，显示当前用户 + 野录音
- [x] 12.4 `syncUploadStatus` 只处理当前用户的录音
- [x] 12.5 登录时自动停止录音，迁移野录音到当前用户（`migrateUnassignedRecordings`）

## 13. 双向退出登录同步

- [x] 13.1 iPhone `AppState.signOut()` 通过 WCSession 发送 signOut 到 Watch
- [x] 13.2 Watch `WatchAuthState.signOut()` 通过 WCSession 发送 signOut 到 iPhone
- [x] 13.3 双方收到通知后执行本地退出，不反向通知避免循环

## 14. 端到端验证

- [x] 14.1 Vault selfhost 单元测试通过
- [ ] 14.2 iOS selfhost 真机端到端测试
- [x] 14.3 Cloud 模式回归：语法正确、默认行为不变
