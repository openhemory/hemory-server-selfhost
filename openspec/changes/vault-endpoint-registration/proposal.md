## Why

当前 Router 使用静态配置 `default_vault_url` 指向单一 Vault 地址，无法适应 Vault 部署在家庭网络/内网穿透等动态环境。Vault 需要像 frp/ngrok 等内网穿透工具一样，主动向 Router 注册自己的可达地址（公网 IP+穿透端口、局域网 IP+端口），让客户端根据网络环境择优选择最快的 endpoint。注册需要支持失效重连和多 endpoint 并存。

## What Changes

- Vault 启动时主动向 Router 注册自己的 endpoint 列表（公网地址、局域网地址等）
- 注册作为独立模块，支持失效检测和重新握手注册
- Router 新增 vault registry API，接收和存储 vault endpoint 注册信息
- Router 可主动探测已注册 vault endpoint 的健康状态
- 每个 vault 可注册多个 endpoint，客户端自行选择最快的
- Vault 启动日志醒目显示当前注册的所有地址
- **BREAKING**: `GET /api/v1/auth/session/vault-endpoint` 响应格式从单一 URL 变为 endpoint 列表

## Capabilities

### New Capabilities
- `vault-endpoint-registration`: Vault 侧的 endpoint 注册模块 — 启动时收集本机地址、向 Router 注册、心跳保活、失效重连、启动日志醒目显示地址。归属 vault 端 infra 层。
- `router-vault-registry`: Router 侧的 vault 注册表管理 — 接收 vault 注册请求、存储多 endpoint、健康探测、提供 endpoint 查询 API。归属 router 端 auth/shared 域。

### Modified Capabilities
- `vault-endpoint-discovery`: 查询接口从返回单一静态 `vault_endpoint` 改为返回 endpoint 列表（含类型、地址、健康状态），客户端择优选择。

## Impact

- **Router**: 新增 vault registry 子域（API + Redis 存储），修改 vault-endpoint 查询接口响应格式
- **Vault**: 新增 `shared/registration.py` 模块，修改 `config.py` 增加 Router 注册相关配置，修改 lifespan 启动逻辑
- **客户端（iOS/Watch）**: 需适配新的 endpoint 列表响应格式，实现择优选择逻辑（后续变更）
- **依赖**: Vault → Router 注册 API（httpx），Router → Vault 健康探测（httpx），Router → Redis（endpoint 存储）
- **向后兼容**: 旧客户端仍可使用列表中第一个 endpoint 作为 fallback
