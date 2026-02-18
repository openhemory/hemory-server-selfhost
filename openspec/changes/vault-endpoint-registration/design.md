## Context

当前 Router 通过静态配置 `default_vault_url`（默认 `https://hemory.net`）向客户端提供 Vault 地址。这在 Vault 部署于固定公网地址时可行，但 Hemory 的典型部署场景是 Vault 运行在用户家庭网络中，通过内网穿透（frp/ngrok/cloudflare tunnel）暴露到公网。这意味着：

1. Vault 的公网地址可能动态变化（穿透服务重启、IP 变更）
2. 同一 Vault 可能有多个可达路径（局域网直连 vs 公网穿透）
3. 局域网内的客户端走公网穿透是浪费，直连更快更稳定

现有代码中，Vault 已经通过 `httpx` 回调 Router 做 session 验证（`session_validator.py`），说明 Vault→Router 的通信链路已建立。注册机制可以复用相同的认证模式（`service_token`）。

Router 使用 Redis 存储会话状态，vault endpoint 注册信息同样适合存储在 Redis 中（带 TTL 的临时数据）。

## Goals / Non-Goals

**Goals:**
- Vault 启动时自动向 Router 注册自己的所有可达 endpoint
- 支持多种 endpoint 类型：公网（tunnel）、局域网（LAN）、本地（loopback）
- 注册信息带 TTL，Vault 通过心跳保活；心跳失败时自动重新注册
- Router 存储每个 Vault 的 endpoint 列表，支持多 Vault 实例
- Router 可主动探测 endpoint 健康状态
- 客户端查询时获取 endpoint 列表，自行择优
- Vault 启动日志醒目显示所有注册地址
- 注册模块独立，可单独调用重新握手

**Non-Goals:**
- 客户端侧的 endpoint 选择策略（后续变更）
- Vault 集群负载均衡或路由
- 自动发现内网穿透地址（用户需在配置中声明）
- mTLS 或证书级别的 Vault 身份验证（当前阶段用 service_token）

## Decisions

### D1: Vault 身份标识 — 使用 vault_id

每个 Vault 实例需要一个稳定的身份标识，用于 Router 区分不同 Vault。

**方案**: Vault 首次启动时生成 UUID 并持久化到 `{vault_data_path}/.vault_id`，后续启动复用。

**理由**: 比 hostname 或 IP 更稳定，重启不变。持久化到数据目录而非配置，避免用户手动管理。也可通过环境变量 `HEMORY_VAULT_VAULT_ID` 覆盖。

**备选**: 用 MAC 地址或 hostname — 不够稳定，虚拟机/容器场景下可能重复。

### D2: Endpoint 类型分类

每个 endpoint 携带 `type` 标签，帮助客户端做选择：

| type | 含义 | 示例 |
|------|------|------|
| `tunnel` | 公网穿透地址 | `https://vault.example.com:8443` |
| `lan` | 局域网地址 | `http://192.168.1.100:8300` |
| `loopback` | 本机回环 | `http://127.0.0.1:8300` |

**方案**: Vault 配置中声明 endpoint 列表，每项包含 `url` 和 `type`。Vault 自动添加本机监听地址作为 `lan`/`loopback` endpoint。

**理由**: 公网穿透地址无法自动发现（取决于穿透工具配置），必须由用户声明。局域网和本机地址可以自动检测。

### D3: 注册 API 认证 — 复用 service_token

**方案**: 注册 API 使用 `X-Service-Token` header 认证，与现有 session validation 回调使用相同的 `service_token`。

**理由**: 已有基础设施，无需新增认证机制。service_token 是 Vault↔Router 之间的信任凭证，注册操作属于同一信任域。

**备选**: 用 JWT 签名注册请求 — 过度设计，当前阶段 service_token 足够。

### D4: 存储方案 — Redis Hash + TTL

**方案**: 
- Key: `vault_registry:{vault_id}` — Redis Hash 存储 vault 元信息和 endpoint 列表
- TTL: 5 分钟（心跳间隔 2 分钟，允许 2 次心跳失败后过期）
- 心跳 = 重新注册（全量覆盖 endpoint 列表），刷新 TTL

**理由**: Redis 天然支持 TTL 过期，无需额外清理逻辑。全量覆盖比增量更新简单，endpoint 列表通常很小（2-3 项）。

**备选**: SQLite 持久化 — 注册信息是临时的，Vault 下线后应自动消失，Redis TTL 更合适。

### D5: 健康探测 — Router 主动 GET /health

**方案**: Router 在客户端查询 endpoint 时，对每个 endpoint 异步调用 `GET /health`，将结果缓存 30 秒。超时 2 秒视为不可达。

**理由**: 按需探测而非定时轮询，避免无客户端时的无效流量。缓存 30 秒避免频繁探测。Vault 已有 `/health` 端点。

**备选**: Vault 心跳时上报自身健康状态 — 无法反映 Router→Vault 的实际可达性。

### D6: 注册模块设计 — 独立 asyncio Task

**方案**: Vault 侧注册逻辑封装为 `VaultRegistrar` 类，在 FastAPI lifespan 中启动为后台 asyncio Task。提供 `register()` 和 `stop()` 方法，支持外部触发重新注册。

心跳循环：
```
while running:
    try:
        await register_with_router()
        await asyncio.sleep(heartbeat_interval)
    except Exception:
        log error
        await asyncio.sleep(retry_interval)
```

**理由**: asyncio Task 比线程更轻量，与 FastAPI 的 async 生态一致。独立类方便测试和手动触发。

### D7: 启动日志格式

Vault 启动时在日志中醒目显示注册信息：

```
╔══════════════════════════════════════════════════════╗
║  Hemory Vault v0.1.0 — Endpoint Registration        ║
╠══════════════════════════════════════════════════════╣
║  Vault ID:  a1b2c3d4-...                            ║
║  Router:    http://127.0.0.1:8033                    ║
║                                                      ║
║  Endpoints:                                          ║
║    🌐 tunnel  https://vault.example.com:8443         ║
║    🏠 lan     http://192.168.1.100:8300              ║
║    💻 loopback http://127.0.0.1:8300                 ║
║                                                      ║
║  Status: ✅ Registered                               ║
╚══════════════════════════════════════════════════════╝
```

失败时显示 `❌ Registration Failed` 并附原因。

### D8: Router 查询 API 响应格式

修改 `GET /api/v1/auth/session/vault-endpoint` 返回：

```json
{
  "vaultId": "a1b2c3d4-...",
  "endpoints": [
    {"url": "https://vault.example.com:8443", "type": "tunnel", "healthy": true},
    {"url": "http://192.168.1.100:8300", "type": "lan", "healthy": null}
  ],
  "registeredAt": "2026-02-17T10:00:00Z",
  "fallbackUrl": "https://hemory.net"
}
```

- `healthy`: `true`/`false`/`null`（未探测）
- `fallbackUrl`: 保留 `default_vault_url` 作为兜底，向后兼容

## Risks / Trade-offs

- **[Risk] Vault 配置错误导致注册无效 endpoint** → Mitigation: Router 健康探测标记不可达；客户端应有 fallback 逻辑
- **[Risk] service_token 泄露导致恶意注册** → Mitigation: 当前阶段可接受（私有部署），未来可升级为 mTLS
- **[Risk] Redis 不可用导致注册信息丢失** → Mitigation: Vault 心跳会自动重新注册；客户端有 fallbackUrl
- **[Risk] 健康探测增加延迟** → Mitigation: 30 秒缓存 + 2 秒超时上限；客户端可并行尝试多个 endpoint
- **[Trade-off] 公网穿透地址需手动配置** → 自动发现需要集成各穿透工具 API，复杂度过高，手动配置更可靠
- **[Trade-off] 全量覆盖注册 vs 增量更新** → 全量更简单，endpoint 列表很小（<5 项），性能不是问题
