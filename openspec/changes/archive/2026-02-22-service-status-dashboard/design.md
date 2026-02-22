## Context

Hemory 系统由三个 FastAPI 服务组成：Router (8033)、Vault (8034)、Worker (8035)。各服务依赖 Redis、Azure Storage/Speech、Supabase、OpenRouter LLM、本地文件系统、FFmpeg 等外部服务。

现状：
- Router `/health` 返回 `{"status": "healthy"}`，无依赖检查
- Vault `/health` 检查 storage 可写性和 voiceprint 模型，但格式不统一
- Worker `/health` 返回 `{"status": "healthy"}`，无依赖检查
- 没有聚合视图，运维需逐个访问各服务端口排查问题

已有基础设施：
- `httpx` 已在 Router 和 Vault 的依赖中
- `Jinja2` 已在 Router 的 requirements.txt 中
- Vault 通过 Redis 注册表向 Router 注册自己的地址（`store_vault_registry`）
- Router 的 `shared/redis.py` 提供 `RedisService` 单例

## Goals / Non-Goals

**Goals:**
- 各服务 `/health` 返回统一格式，包含依赖检查结果、延迟、uptime、version
- Router 提供 `GET /status` 聚合端点，并行探测所有服务健康状态
- `/status` 支持 JSON 和 HTML 两种输出格式（内容协商）
- HTML 页面自包含（内联 CSS/JS），卡片式布局，自动刷新
- 错误汇总数组，一眼定位问题

**Non-Goals:**
- 不引入 Prometheus/Grafana 等重量级监控
- 不做历史数据存储或趋势分析
- 不做告警推送（后续可扩展）
- 不对 `/status` 端点做认证（运维需随时访问）
- 不检查 Watch App / iOS App 状态（客户端不适用服务端健康检查）

## Decisions

### D1: 统一健康响应格式

所有服务的 `/health` 返回相同的 JSON 结构：

```json
{
  "status": "healthy | degraded | unhealthy",
  "service": "hemory-router",
  "version": "2.0.0",
  "uptime_seconds": 12345,
  "timestamp": "2026-02-22T10:00:00Z",
  "checks": {
    "<name>": {
      "status": "healthy | unhealthy",
      "latency_ms": 2,
      "error": null
    }
  }
}
```

**Rationale**: 统一格式使 `/status` 聚合端点可以用相同逻辑处理所有服务的响应，也方便未来接入外部监控系统。`status` 三级状态（healthy/degraded/unhealthy）足够表达服务状态：所有检查通过=healthy，非关键检查失败=degraded，关键检查失败=unhealthy。

**Alternative considered**: 每个服务自定义格式 → 聚合端点需要为每个服务写适配器，维护成本高。

### D2: Router `/status` 聚合策略

Router 作为中心节点，通过 `httpx.AsyncClient` 并行请求各服务的 `/health`，设 3 秒超时。

- Router 自身的健康检查直接调用本地 checker 函数（不走 HTTP）
- Vault URL 从 Redis 注册表动态获取（已有 `store_vault_registry`），fallback 到配置的 `VAULT_HEALTH_URL`
- Worker URL 通过 `WORKER_HEALTH_URL` 环境变量配置

**Rationale**: Vault 已有注册机制，优先使用动态发现；Worker 目前没有注册机制，用静态配置即可。并行请求避免串行等待导致响应慢。3 秒超时在服务不可达时快速失败。

**Alternative considered**: 所有服务都走静态配置 → 简单但无法利用已有的 Vault 注册机制，且 Vault 地址可能变化。

### D3: 内容协商策略

`GET /status` 通过两种方式决定输出格式：
1. `?format=json` / `?format=html` 查询参数（优先）
2. `Accept` header：`text/html` → HTML，其他 → JSON

**Rationale**: 查询参数方便 curl 调试（`curl /status?format=json`），Accept header 让浏览器自动获得 HTML 页面。查询参数优先级更高，避免浏览器 Accept header 干扰 API 调试。

### D4: HTML 页面自包含设计

HTML 状态页面使用 Jinja2 模板渲染，内联所有 CSS 和 JS，无外部依赖。页面通过 `fetch('/status?format=json')` 每 15 秒自动刷新。

**Rationale**: 自包含页面无需部署静态资源，在任何环境（本地开发、生产）都能直接使用。15 秒刷新间隔在实时性和服务器负载之间取得平衡。

**Alternative considered**: 使用 React UI 项目 → 需要额外构建部署，且状态页面应独立于主 UI，在 UI 挂掉时仍可访问。

### D5: 各服务检查项分类

将检查项分为 critical（关键）和 non-critical（非关键）：

**Router**:
- critical: `redis`（核心状态存储）
- non-critical: `azure_storage`, `azure_speech`, `supabase`, `openrouter_llm`

**Vault**:
- critical: `storage`（核心数据存储）
- non-critical: `voiceprint_model`, `jwt_verifier`

**Worker**:
- critical: `vault_connectivity`（核心依赖）
- non-critical: `ffmpeg`

状态判定逻辑：
- 所有检查通过 → `healthy`
- 仅 non-critical 失败 → `degraded`
- 任何 critical 失败 → `unhealthy`

**Rationale**: 区分关键和非关键依赖，避免非核心服务（如 LLM）暂时不可用就将整个服务标记为 unhealthy。

### D6: 模块结构

新增 `router/app/status/` 子域，遵循 Router 的 DDD 结构：

```
router/app/status/
├── __init__.py
├── api.py          # /status 路由，内容协商，聚合逻辑
├── checker.py      # Router 本地依赖检查函数
├── models.py       # Pydantic 响应模型
└── templates/
    └── status.html # Jinja2 自包含 HTML 模板
```

**Rationale**: 遵循 Router arch spec 的 DDD 子域划分约束。status 是独立的运维子域，不属于现有的 auth/transcription/agent/health 子域。`checker.py` 封装各依赖的检查逻辑，`api.py` 负责聚合和路由。

### D7: 安全边界

- `/status` 和 `/health` 不需要认证
- 不暴露敏感信息（密钥、连接字符串、内部 IP）
- 错误信息只显示类型（如 "connection refused"），不暴露堆栈
- Redis 密码、Azure key 等不出现在响应中

## Risks / Trade-offs

- **[Risk] 健康检查增加延迟**: 深度检查（Redis PING、Azure 连接）会增加 `/health` 响应时间 → Mitigation: 各检查设独立超时（1-2秒），并行执行，总体控制在 3 秒内
- **[Risk] 检查本身可能失败**: 检查代码 bug 导致 `/health` 500 → Mitigation: 每个检查用 try/except 包裹，单个检查失败不影响其他检查和整体响应
- **[Risk] Vault 动态发现失败**: Redis 不可用时无法获取 Vault 地址 → Mitigation: fallback 到 `VAULT_HEALTH_URL` 静态配置
- **[Trade-off] HTML 页面内联 vs 外部资源**: 内联导致 HTML 文件较大 → 可接受，状态页面不是高频访问，且避免了静态资源部署问题
- **[Trade-off] 无认证的 `/status`**: 暴露服务状态信息 → 可接受，不包含敏感数据，且运维需要随时访问；生产环境可通过 nginx 限制访问来源
