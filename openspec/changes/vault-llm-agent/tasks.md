## 1. pi-bridge 微服务基础

- [x] 1.1 创建 `pi-bridge/` 顶级目录，初始化 `package.json`（依赖 `@mariozechner/pi-ai`），创建 `package-lock.json`
- [x] 1.2 实现 `pi-bridge/server.mjs` — HTTP server 核心框架：端口配置、`GET /health`、SIGTERM 优雅关闭、Node.js >= 20 版本检查
- [x] 1.3 实现 providers.json 加载与解析 — 启动时从 `PI_BRIDGE_CONFIG_DIR` 加载，环境变量 `api_key_env` 解析，缺失时使用内置默认配置
- [x] 1.4 实现配置热重载 — `fs.watch` 监听 providers.json 变更 + `POST /v1/config/reload` 手动触发
- [x] 1.5 实现 prompt 文件管理 — `prompt_id` 到文件路径映射，每次请求从磁盘读取，优先级（system_prompt > prompt_id）

## 2. pi-bridge LLM API 端点

- [x] 2.1 实现 `POST /v1/complete` — 通过 pi-ai `getModel()` + `complete()` 调用 LLM，统一请求/响应格式，错误处理（provider 未配置 422、key 缺失 500）
- [x] 2.2 实现 `POST /v1/stream` — 通过 pi-ai `stream()` 返回 SSE 格式流式响应
- [x] 2.3 实现 `GET /v1/models` — 列出已配置 provider 及其模型
- [x] 2.4 实现 fallback 链 — 未指定 provider 且默认 provider 失败时按 `routing.fallback_chain` 顺序重试

## 3. pi-bridge Agent 循环

- [x] 3.1 实现 `POST /v1/agent/run` — agent loop（LLM → tool_calls → 执行 → 追加结果 → 再次调用），max_iterations 限制，返回 steps 和 total_usage
- [x] 3.2 实现内置工具 `read_file` 和 `write_file` — 路径限制在 vault_data_path 内，防止路径遍历

## 4. pi-bridge 图片生成

- [x] 4.1 实现 `POST /v1/image/generate` — 调用 routing.image 配置的 provider，返回 base64 图片；未配置时返回 422

## 5. pi-bridge Docker 部署

- [x] 5.1 创建 `pi-bridge/Dockerfile` — Node.js 20 slim 镜像，npm ci --production
- [x] 5.2 更新 `docker-compose.yml` — 新增 pi-bridge service，healthcheck，vault depends_on，环境变量传递

## 6. Vault LLM 客户端子域

- [x] 6.1 创建 `vault/src/hemory_vault/llm/__init__.py` 和 `models.py` — LLMResponse、AgentResult、ImageResult、LLMTimeoutError、LLMUnavailableError 数据模型
- [x] 6.2 实现 `vault/src/hemory_vault/llm/client.py` — PiBridgeClient：complete()、stream()、agent_run()、generate_image()、health_check()，httpx 异步客户端，超时 300s
- [x] 6.3 实现 `vault/src/hemory_vault/llm/process.py` — PiBridgeProcess：ensure_running()、子进程启动/关闭/崩溃重启（最多 3 次，间隔 2s）
- [x] 6.4 更新 `vault/src/hemory_vault/config.py` — 新增 `pi_bridge_url` 配置项（默认 `http://localhost:3100`），空字符串表示禁用
- [x] 6.5 更新 Vault 启动流程（cli.py / lifespan） — 启动时调用 PiBridgeProcess.ensure_running()，关闭时发送 SIGTERM

## 7. summarize 模块迁移

- [x] 7.1 创建默认 prompt 文件 — `pi-bridge/defaults/prompts/summarize.md` 和 `context.md`，从 `summarize/services.py` 中的硬编码常量提取
- [x] 7.2 修改 `summarize/services.py` — LLM 调用从 OpenAI SDK 切换到 PiBridgeClient.complete()，使用 prompt_id 引用外置 prompt
- [x] 7.3 实现 legacy 回退 — pi_bridge_url 为空或不可达时回退到 OpenAI SDK 直调，保留 `_call_llm_legacy()` 方法

## 8. Orchestrator LLM 步骤

- [x] 8.1 在 `profiles.py` 注册新步骤类型 — `llm_process`、`content_enrichment`、`image_generation`，配置 `execution: "vault"`、`provider: "hemory_llm"`
- [x] 8.2 更新 `conversation_segmentation` 步骤 — 执行方式改为通过 pi-bridge 调用
- [x] 8.3 在 Orchestrator engine 中实现 Vault 侧步骤执行 — 检测 `execution: "vault"` 步骤，直接调用 PiBridgeClient 而非等 Worker lease
- [x] 8.4 实现 LLM 步骤并发控制 — circuit breaker 限制 `llm_max_concurrent`，步骤失败按 `max_retries` 重试

## 9. 测试与验证

- [x] 9.1 pi-bridge 端点测试 — /health、/v1/complete、/v1/stream、/v1/agent/run、/v1/models 基本功能验证
- [x] 9.2 PiBridgeClient 单元测试 — mock pi-bridge HTTP 响应，测试 complete/stream/agent_run/health_check
- [x] 9.3 summarize 迁移测试 — 验证通过 pi-bridge 和 legacy 模式都能正常生成摘要
- [x] 9.4 Orchestrator LLM 步骤测试 — 验证 vault 侧步骤执行、DAG 下游触发、失败重试
- [x] 9.5 端到端集成测试 — Vault 启动时自动拉起 pi-bridge，完成一次完整的摘要生成流程

## 10. Model Tier 路由

- [x] 10.1 更新 `providers.json` — 新增 `routing.model_tiers` 配置（`cheap_1m` / `sota_1m`），每个 tier 定义各 provider 的具体模型 ID
- [x] 10.2 更新 `server.mjs` — 实现 `resolveModelTier()` 和 `resolveEffectiveModel()`，handleComplete / handleStream / handleAgentRun 使用 `resolveEffectiveModel()` 解析模型
- [x] 10.3 更新 `PiBridgeClient.complete()` — 新增 `model_tier` 可选参数，传入 pi-bridge 请求体
- [x] 10.4 创建 `providers.example.json` — 示例配置文件，含 model_tiers 定义

## 11. AI 对话分段

- [x] 11.1 创建 `vault/src/hemory_vault/timeline/ai_split.py` — 读取 SRT → 调用 PiBridgeClient（model_tier="cheap_1m", prompt_id="auto_split_timeline"） → 验证 JSON → 持久化 ai_split.json
- [x] 11.2 新增 `timeline/api.py` 端点 — `GET /{date}/ai-split`（缓存读取）和 `POST /{date}/ai-split`（生成，支持 force 参数和 SRT 新鲜度检查）
- [x] 11.3 创建 prompt 模板 — `pi-bridge/defaults/prompts/auto_split_timeline.md`（v1.0，含 ASR 纠错、类别系统、key_topics 提取）
- [x] 11.4 iOS 数据模型 — `AISplitSegment`（title/summary/start_time/end_time/category/key_topics）、`AISplitCategory` 枚举、`AISplitResponse`
- [x] 11.5 iOS 服务层 — `TimelineService.fetchAISplit(for:force:)`，POST 请求，120s 超时
- [x] 11.6 iOS ViewModel — `TimelineViewModel` 新增 aiSplitSegments / showAISplit / isLoadingAISplit / loadAISplit(force:)
- [x] 11.7 iOS UI — `AISplitOverlayView`（类别颜色、FlowLayout 标签）、HomeView AI 分段按钮（含重新生成 context menu）、HealthLayerToggleView AI 分段 toggle
- [x] 11.8 注册 Xcode 项目 — AISplitOverlayView.swift 加入 project.pbxproj

## 12. HTTP 代理支持

- [x] 12.1 更新 `docker-compose.yml` — pi-bridge 服务新增 `HTTP_PROXY` / `HTTPS_PROXY` / `NO_PROXY` 环境变量透传
