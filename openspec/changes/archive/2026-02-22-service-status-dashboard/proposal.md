## Why

当前 Hemory 系统由 Router、Vault、Worker 三个服务组成，各自依赖 Redis、Azure Storage、Supabase 等外部服务。现有 `/health` 端点仅返回简单状态，无法检测依赖服务的连通性，也没有统一的聚合视图。运维人员需要逐个检查各服务，无法快速定位问题。需要一个中心化的状态监控面板，实时显示所有服务及其依赖的健康状况。

## What Changes

- **Router**: 新增 `/status` 聚合端点，并行探测所有服务的 `/health`，返回 JSON 或 HTML 页面
- **Router**: 增强 `/health` 端点，深度检查 Redis、Azure Storage、Azure Speech、Supabase、OpenRouter LLM 的连通性和延迟
- **Vault**: 增强 `/health` 端点，返回统一格式，检查 storage、voiceprint model、JWT verifier
- **Worker**: 增强 `/health` 端点，返回统一格式，检查 Vault 连通性、FFmpeg 可用性
- **Router**: 新增 HTML 状态页面，卡片式布局显示各服务状态，自动刷新
- **配置**: 新增 `VAULT_HEALTH_URL`、`WORKER_HEALTH_URL`、`STATUS_CHECK_TIMEOUT` 环境变量

## Capabilities

### New Capabilities
- `service-status-aggregation`: Router 聚合所有服务的健康状态，提供统一的 `/status` 端点（JSON + HTML）
- `dependency-health-checks`: 各服务深度检查其依赖服务（Redis、Azure、Supabase、FFmpeg 等）的连通性和延迟

### Modified Capabilities
- `spec.local.router.ops_health`: 从简单状态返回升级为深度依赖检查，返回统一格式（status、checks、uptime、version）

## Impact

**代码改动**:
- `router/app/status/` — 新增模块（api.py, checker.py, models.py, templates/status.html）
- `router/app/health/api.py` — 增强为深度检查
- `router/app/main.py` — 注册 status router，记录启动时间
- `router/app/shared/config.py` — 新增 Vault/Worker URL 配置
- `vault/src/hemory_vault/ingest/api.py` — 增强 /health 返回格式
- `worker/src/hemory_worker/api.py` — 增强 /health 返回格式

**依赖**:
- 无新增外部依赖（使用已有的 httpx、Jinja2）

**API 变更**:
- `GET /health` — 响应格式扩展（向后兼容，新增 checks、uptime、version 字段）
- `GET /status` — 新增端点（无破坏性变更）

**运维影响**:
- 提供统一监控入口，简化故障排查
- 不需要认证，运维可随时访问
