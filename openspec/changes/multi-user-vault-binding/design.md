## Context

当前架构中，Vault 启动时通过 `/api/v1/vault/register` 向 Router 注册（Redis TTL 5min 心跳续期），所有用户共享同一个 Vault。登录和 token 刷新时，`get_preferred_vault_url()` 取第一个注册的 vault 返回给客户端。用户身份由 Apple ID → SHA-256 → 16 位 hex `user_id` 映射，存储在 Redis `user:{user_id}` 中。

本次改动需要在不破坏现有单 Vault 用户体验的前提下，引入用户级别的 Vault 绑定关系。

涉及四个端：Vault（claim 机制）、Router（绑定存储 + 路由）、iOS App（向导 UI）、Watch App（提示 UI）。

## Goals / Non-Goals

**Goals:**
- 用户首次登录时通过向导绑定到一个 Vault（自部署扫码 或 SaaS 自动分配）
- 绑定关系永久持久化，后续登录自动路由到对应 Vault
- 自部署 Vault 通过密码保护的管理页生成一次性 QR 码，iOS 扫码完成绑定
- Watch App 未绑定时提示到 iPhone 完成设置，不阻塞本地录音
- 向后兼容：旧客户端忽略新增的 `bound` 字段，行为不变

**Non-Goals:**
- 解绑/换绑 Vault（后续迭代）
- 多 Vault 绑定（一个用户同时绑定多个 Vault）
- SaaS Vault 池的自动负载均衡（初期硬编码默认 vault）
- Vault 管理页的完整管理功能（初期仅 QR 码生成）
- Vault 间数据迁移

## Decisions

### D1: 绑定关系存储 — Redis + SQLite 双写

**选择**: Router 端 Redis Hash（运行时查询）+ SQLite（持久化备份），启动时从 SQLite 恢复到 Redis。

**理由**: Redis 是现有的运行时存储，查询快；但 Redis 可能重启丢数据，绑定关系是永久数据不能丢。SQLite 零依赖、单文件，适合 Router 这种单实例部署场景。

**替代方案**:
- 纯 Redis + RDB/AOF 持久化：依赖 Redis 配置正确，不够可控
- PostgreSQL：引入新依赖，当前规模不需要
- 纯文件 JSON：并发写不安全

**数据模型**:
```sql
CREATE TABLE user_vault_binding (
    user_id    TEXT PRIMARY KEY,
    vault_id   TEXT NOT NULL,
    bound_at   TEXT NOT NULL,  -- ISO 8601
    source     TEXT NOT NULL,  -- 'self_hosted' | 'saas'
    vault_name TEXT            -- 用户可见的备注名
);
```

Redis Key: `user_vault_binding:{user_id}` → Hash `{vault_id, bound_at, source, vault_name}`，不设 TTL。

### D2: Vault Claim 机制 — 一次性 QR 码 + 回调验证

**选择**: Vault 管理页生成 QR 码（含 vault_id + 一次性 claim_token），iOS 扫码后发给 Router，Router 回调 Vault `/claim/verify` 验证。

**理由**: 
- QR 码是最直观的配对方式，用户无需手动输入长字符串
- 一次性 token 防止截获重放
- Router 回调验证确保 vault_id 不可伪造（必须 vault 在线且确认）

**QR 码内容格式**:
```
hemory://claim?v={vault_id}&t={claim_token}
```
使用 deeplink 格式，iOS 可通过相机或 App 内扫码识别。

**Claim Token 生命周期**:
- 生成时存入 Vault 内存（dict），TTL 5 分钟
- 验证时立即销毁（一次性）
- Vault 重启后所有未使用的 token 失效（可接受，重新生成即可）

### D3: Vault 管理页认证 — HTTP Basic Auth

**选择**: 使用 HTTP Basic Auth，密码从 `.env` 的 `HEMORY_VAULT_ADMIN_PASSWORD` 读取。

**理由**: 最简单的认证方式，无需引入 session/cookie 管理。管理页仅用于生成 QR 码，访问频率极低。

**替代方案**:
- OAuth/OIDC：过度设计
- API Key in URL：不安全（URL 可能被日志记录）
- 无认证 + 仅局域网：不够安全，用户可能暴露端口

### D4: 绑定流程中的 Vault 在线验证

**选择**: 扫码绑定时，Router 必须能回调 Vault 的 `/claim/verify` 接口。如果 Vault 离线，绑定失败。

**理由**: 确保绑定的 vault_id 真实存在且用户确实拥有该 Vault 的管理权限（通过 claim_token 证明）。

**回调认证**: Router 使用现有的 `X-Service-Token` 机制调用 Vault。

### D5: 登录响应新增 `bound` 字段

**选择**: 在 `TokenResponse` 中新增可选字段 `bound: bool`，未绑定时为 `false`。

**理由**: 客户端需要知道是否要展示向导。使用独立字段而非复用 `vault_endpoint`（null 表示未绑定），因为未绑定时仍需返回 fallback URL 供旧客户端使用。

### D6: Router 端路由逻辑变更

**选择**: `get_preferred_vault_url()` → `get_vault_url_for_user(user_id)`，先查 binding，有则返回绑定的 vault 的 endpoint；无则返回 fallback。

**查询路径**:
1. Redis `user_vault_binding:{user_id}` → 获取 `vault_id`
2. Redis `vault_registry:{vault_id}` → 获取 endpoints
3. 从 endpoints 中选择首选 URL（优先 tunnel）
4. 如果 vault 未注册（离线），返回 fallback + 标记 `vault_online: false`

### D7: 管理页技术选型 — FastAPI 内嵌静态 HTML

**选择**: 在 Vault 的 FastAPI app 中直接 mount 静态 HTML 页面（单文件 HTML + 内联 JS），不引入 Jinja2 或前端框架。

**理由**: 管理页功能极简（显示 vault_id + 生成 QR 码按钮 + 显示 QR 码），单文件 HTML 足够。避免引入模板引擎依赖。QR 码使用 `qrcode.js`（CDN 引入或内联）在浏览器端生成。

## Risks / Trade-offs

**[Redis 重启丢失绑定数据]** → SQLite 持久化备份 + 启动时自动恢复。恢复逻辑在 Router 启动的 lifespan 中执行。

**[Vault 离线时无法绑定]** → 预期行为。用户需确保 Vault 在线且已注册到 Router 后再扫码。管理页本身就需要 Vault 在线才能访问。

**[QR 码被第三方截获]** → 一次性 token + 5 分钟 TTL + 用后即毁。攻击窗口极小。如果被截获并先于用户使用，用户扫码时会失败，需重新生成。

**[管理页密码泄露]** → 密码仅存在于 `.env` 文件，不进入代码仓库。建议用户仅在局域网内访问管理页。

**[SQLite 并发写入]** → Router 单实例部署，不存在多进程并发写入问题。如果未来多实例部署，需迁移到 PostgreSQL。

**[旧客户端兼容性]** → `bound` 字段为可选，旧客户端忽略。`vault_endpoint` 语义变化（从全局首选变为用户绑定），但值的格式不变（仍是 URL string），旧客户端行为不受影响。

## Migration Plan

1. **Router 先行部署**：新增 binding 存储和 API，不影响现有登录流程（无绑定时行为与当前一致）
2. **Vault 部署管理页**：新增 `/claim/*` API 和管理页，不影响现有 ingest 功能
3. **iOS App 发版**：新增向导 UI，检测 `bound` 字段决定是否展示
4. **Watch App 发版**：新增绑定检查提示

回滚策略：Router 移除 binding 查询逻辑即可回退到全局单 Vault 模式，绑定数据保留不删除。

## Open Questions

- SaaS 自动分配的具体策略？初期可硬编码 `default_vault_url` 作为 SaaS vault，后续再实现池化分配。
- 是否需要支持用户查看/管理自己的绑定信息（如在 iOS 设置页显示当前绑定的 Vault）？建议初期不做，后续迭代。
