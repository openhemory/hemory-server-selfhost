## 1. Router: 配置与基础设施

- [x] 1.1 在 `router/app/shared/config.py` 的 Config 类中新增 `vault_health_url`、`worker_health_url`、`status_check_timeout` 字段
- [x] 1.2 在 `router/app/.env.example` 中新增 `VAULT_HEALTH_URL`、`WORKER_HEALTH_URL`、`STATUS_CHECK_TIMEOUT` 配置项
- [x] 1.3 在 `router/app/main.py` 中记录启动时间（模块级变量），供 health/status 使用

## 2. Router: Status 模块结构

- [x] 2.1 创建 `router/app/status/__init__.py`
- [x] 2.2 创建 `router/app/status/models.py`：定义 CheckResult、ServiceStatus、StatusResponse、ErrorItem 等 Pydantic 模型
- [x] 2.3 创建 `router/app/status/checker.py`：实现 Router 本地依赖检查函数（check_redis、check_azure_storage、check_azure_speech、check_supabase、check_openrouter_llm）
- [x] 2.4 创建 `router/app/status/api.py`：实现 `GET /status` 路由，包含并行探测、聚合逻辑、内容协商（JSON/HTML）
- [x] 2.5 创建 `router/app/status/templates/status.html`：自包含 HTML 模板（内联 CSS/JS，卡片布局，15 秒自动刷新）
- [x] 2.6 在 `router/app/main.py` 中注册 status router

## 3. Router: 增强 /health 端点

- [x] 3.1 重写 `router/app/health/api.py`：调用 checker.py 中的检查函数，返回统一格式（status、service、version、uptime_seconds、timestamp、checks）
- [x] 3.2 实现 critical/non-critical 检查分类逻辑：Redis 为 critical，其他为 non-critical
- [x] 3.3 保留 `GET /ready` 端点作为轻量级就绪检查

## 4. Vault: 增强 /health 端点

- [x] 4.1 修改 `vault/src/hemory_vault/ingest/api.py` 中的 `/health` 端点：返回统一格式（status、service、version、uptime_seconds、timestamp、checks）
- [x] 4.2 增加 storage 检查中的 `disk_free_gb` 字段
- [x] 4.3 增加 jwt_verifier 检查（请求 Router JWKS URL，处理 disabled 状态）
- [x] 4.4 增加 voiceprint_model 检查中的 disabled 状态处理
- [x] 4.5 实现 critical/non-critical 分类：storage 为 critical，voiceprint_model 和 jwt_verifier 为 non-critical

## 5. Worker: 增强 /health 端点

- [x] 5.1 修改 `worker/src/hemory_worker/api.py` 中的 `/health` 端点：返回统一格式（status、service、version、uptime_seconds、timestamp、checks）
- [x] 5.2 实现 vault_connectivity 检查（请求 Vault `/health`，测量延迟）
- [x] 5.3 实现 ffmpeg 检查（执行 `ffmpeg -version`，提取版本信息）
- [x] 5.4 实现 critical/non-critical 分类：vault_connectivity 为 critical，ffmpeg 为 non-critical

## 6. 测试验证

- [x] 6.1 运行 Router 现有测试，确保无回归
- [x] 6.2 运行 Vault 现有测试，确保无回归
- [x] 6.3 运行 Worker 现有测试，确保无回归
