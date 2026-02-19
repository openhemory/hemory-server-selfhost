## 1. Vault 配置扩展

- [x] 1.1 在 `vault/src/hemory_vault/config.py` 的 `VaultConfig` 中新增字段：`vault_id`（Optional[str]）、`registration_enabled`（bool, default=True）、`registration_endpoints`（list, default=[]）、`router_url`（str, default="http://127.0.0.1:8033"）
- [x] 1.2 实现 endpoint 列表的 Pydantic 验证：每项包含 `url`（合法 HTTP/HTTPS）和 `type`（enum: tunnel/lan/loopback）

## 2. Vault ID 生成与持久化

- [x] 2.1 在 `vault/src/hemory_vault/shared/` 新建 `vault_identity.py`，实现 `get_or_create_vault_id(config: VaultConfig) -> str`：优先环境变量 → 读取 `.vault_id` 文件 → 生成 UUID 并写入文件
- [x] 2.2 添加 UUID 格式验证，非法格式抛出 `ValueError`
- [x] 2.3 编写 `vault/tests/test_vault_identity.py` 测试首次生成、复用、环境变量覆盖、格式验证

## 3. VaultRegistrar 核心模块

- [x] 3.1 在 `vault/src/hemory_vault/shared/` 新建 `registration.py`，实现 `VaultRegistrar` 类，包含 `__init__(config, vault_id, endpoints)`、`start()`、`stop()`、`register()` 方法
- [x] 3.2 实现 `register()` 方法：通过 httpx POST `/api/v1/vault/register`，携带 `X-Service-Token` header 和 JSON body（vaultId + endpoints）
- [x] 3.3 实现心跳循环：注册成功后每 2 分钟重新注册，失败时 30 秒重试 + 指数退避（最大 5 分钟）
- [x] 3.4 实现 `start()` 方法：创建 asyncio Task 运行心跳循环
- [x] 3.5 实现 `stop()` 方法：取消 asyncio Task，等待最多 5 秒优雅退出
- [x] 3.6 实现自动检测本机监听地址：根据 host 判断 loopback/lan，`0.0.0.0` 时检测局域网 IP

## 4. Vault 启动日志

- [x] 4.1 在 `registration.py` 中实现 `_log_registration_banner()` 方法：框线格式输出 vault_id、router_url、endpoint 列表、注册状态
- [x] 4.2 注册成功显示 `✅ Registered`，失败显示 `❌ Registration Failed: {reason}`，禁用时输出简单日志

## 5. Vault Lifespan 集成

- [x] 5.1 修改 `vault/src/hemory_vault/ingest/api.py` 的 `create_app()` lifespan：启动阶段调用 `get_or_create_vault_id()`，收集 endpoint 列表，创建并启动 `VaultRegistrar`
- [x] 5.2 修改 lifespan 关闭阶段：调用 `VaultRegistrar.stop()`
- [x] 5.3 确保注册失败不阻止 Vault 启动（仅记录错误日志）

## 6. Vault 测试

- [x] 6.1 编写 `vault/tests/test_registration.py`：测试 VaultRegistrar 注册成功、认证失败、网络错误、心跳保活、stop 优雅退出（使用 httpx mock）
- [x] 6.2 编写启动日志格式测试：验证框线格式输出内容

## 7. Router 数据模型与 Redis 存储

- [x] 7.1 在 `router/app/` 新建 `vault/` 子域目录，包含 `__init__.py`、`api.py`、`models.py`、`services.py`
- [x] 7.2 在 `models.py` 定义 Pydantic 模型：`VaultRegisterRequest`（vaultId, endpoints[]）、`VaultRegisterResponse`、`VaultEndpointItem`（url, type, healthy）、`VaultEndpointListResponse`（vaultId, endpoints[], registeredAt, fallbackUrl）
- [x] 7.3 在 `router/app/shared/redis.py` 的 `RedisService` 中新增方法：`store_vault_registry(vault_id, endpoints)`、`get_vault_registry(vault_id)`、`list_vault_registries()`，使用 `vault_registry:{vault_id}` Key + 300s TTL

## 8. Router 注册 API

- [x] 8.1 在 `router/app/vault/api.py` 实现 `POST /api/v1/vault/register`：验证 X-Service-Token → 验证请求体 → 存储到 Redis → 返回 201
- [x] 8.2 处理 service_token 为空时跳过认证检查
- [x] 8.3 在 `router/app/main.py` 注册 vault router：`app.include_router(vault_router, prefix="/api/v1")`

## 9. Router 健康探测

- [x] 9.1 在 `router/app/vault/services.py` 实现 `probe_endpoint_health(endpoint_url) -> bool|None`：GET /health，2s 超时，结果缓存到 Redis 30s
- [x] 9.2 实现 `get_endpoints_with_health(vault_id) -> list`：从 registry 读取 endpoints，附加 health 状态（优先读缓存，缓存 miss 时异步触发探测返回 null）

## 10. Router vault-endpoint 查询接口改造

- [x] 10.1 修改 `router/app/auth/api.py` 的 `GET /api/v1/auth/session/vault-endpoint`：从 Redis vault registry 读取 endpoint 列表，附加 health 状态，返回新格式（含 fallbackUrl）
- [x] 10.2 修改登录响应中 `vault_endpoint` 字段的取值逻辑：优先使用已注册 Vault 的 tunnel endpoint URL，无注册时 fallback 到 `default_vault_url`
- [x] 10.3 确保旧客户端兼容：`vault_endpoint` 字段保持 string 类型不变

## 11. Router 测试

- [x] 11.1 编写 `router/tests/test_vault_registry.py`：测试注册 API（成功、认证失败、格式错误）、Redis 存储（TTL、全量覆盖）、查询接口（有注册/无注册/多 endpoint）
- [x] 11.2 编写健康探测测试：探测成功/失败/超时、缓存命中/过期
- [x] 11.3 编写向后兼容测试：验证登录响应中 vault_endpoint 字段仍为 string

## 12. Spec 同步

- [x] 12.1 将 `specs/vault-endpoint-registration/spec.md` 同步到 `openspec/specs/local/vault/inf_vault-endpoint-registration/spec.md`
- [x] 12.2 将 `specs/router-vault-registry/spec.md` 同步到 `openspec/specs/local/router/app_vault-registry/spec.md`
- [x] 12.3 将 `specs/vault-endpoint-discovery/spec.md` delta 合并到 `openspec/specs/domain/auth/vault-endpoint-discovery/spec.md`
