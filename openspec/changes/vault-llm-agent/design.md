# Design: Vault LLM Agent — pi-bridge 内嵌微服务统一 LLM 层

## Context

Vault 当前通过 `summarize/services.py` 中硬编码的 OpenAI SDK 调用 LLM，仅支持 OpenRouter 单一 provider。Orchestrator 已注册 `conversation_segmentation` 步骤（provider: `openrouter_llm`），但 LLM 执行层尚未实现。

pi-mono（`badlogic/pi-mono`，18K stars）是成熟的 TypeScript AI agent 工具包，其底层模块 `@mariozechner/pi-ai` 提供统一的 20+ provider LLM API 抽象，极轻量（2 个依赖），支持流式、工具调用、图片输入等。

本 design 将 pi-ai 包装为 HTTP 微服务（pi-bridge），内嵌到 Vault 部署包中，作为所有 LLM/Agent 调用的统一入口。

## Goals / Non-Goals

**Goals:**
- 所有 LLM 调用统一通过 pi-bridge，Vault/Worker Python 代码不再直接依赖 openai SDK
- 支持 20+ LLM provider（OpenRouter、Gemini、Anthropic、Ollama 等），用户可自由切换
- LLM 配置（provider、model、API key）和 prompt 模板外置为文件，支持热重载，无需重新部署
- 支持 Agent 工具调用循环（LLM → 工具 → 结果 → LLM → 迭代）
- 支持图片生成（Banana 等）
- pi-bridge 随 Vault 启动自动拉起，对用户透明

**Non-Goals:**
- 不实现自定义 pi-agent-core 扩展（第一阶段只用 pi-ai 的 LLM API 层）
- 不支持 OAuth 认证方式的 provider（第一阶段只支持 API key）
- 不实现 prompt 版本管理和 A/B 测试（未来扩展）
- 不替换 pi-bridge 为完整的 pi-coding-agent（过重，含 TUI、会话持久化等不需要的功能）

## Decisions

### 决策 1：pi-ai + 自建 HTTP Wrapper，而非 RPC 模式

**选择**：基于 `@mariozechner/pi-ai` 构建一个极简 Node.js HTTP server（pi-bridge），而不是用 pi-coding-agent 的 RPC 模式。

**理由**：
- pi-coding-agent 的 RPC 是 stdin/stdout 管道协议（JSON Lines），不是 HTTP/WebSocket
- RPC 模式无法动态传入 system prompt（由 AGENTS.md 固定）
- RPC 模式是单会话模型，不支持多并发请求
- pi-ai 是纯 LLM API 层，极轻量（2 个依赖），提供 `getModel()`、`stream()`、`complete()`
- 自建 HTTP wrapper 可完全控制 API 设计、并发、配置注入

**替代方案**：
- Python 原生方案（litellm / openai SDK）：增加 Python 依赖维护负担，且 litellm 依赖链重（100+ 依赖）
- 直接调用各 provider API（httpx）：需要自己实现每个 provider 的协议适配，维护成本高

### 决策 2：pi-bridge 作为 Vault 内嵌服务，不是独立微服务

**选择**：pi-bridge 内嵌在 Vault 部署包中，Docker 模式下作为 compose 服务，本地开发模式下作为 Vault 的子进程。

**理由**：
- 减少运维复杂度：用户部署 Vault 时自动获得 LLM 能力，无需额外配置
- 进程隔离：Node.js 崩溃不影响 Vault Python 进程
- 资源占用极低：pi-ai 无后台进程，仅在请求时加载

**实现**：
- Docker Compose：`pi-bridge` 作为独立 service，与 vault 同一 network，vault 通过 `http://pi-bridge:3100` 访问
- 本地开发：Vault 启动时检测 `pi_bridge_url` 是否可达，不可达则自动 `node pi-bridge/server.mjs` 启动子进程
- 健康检查：`GET /health` 端点，Vault 启动时等待 pi-bridge ready

### 决策 3：配置文件架构 — providers.json + prompts/ 目录

**选择**：LLM 配置和 prompt 模板存放在 `vault_data_path/.pi-bridge/` 目录，与用户数据隔离。

**理由**：
- LLM 配置（model、temperature、max_tokens）和 prompt 需要经常调整迭代
- 文件形式便于版本管理、diff 对比、批量修改
- API key 通过环境变量注入（`api_key_env` 字段引用环境变量名），不落盘

**配置结构**：
```
vault_data_path/.pi-bridge/
├── providers.json         # Provider 路由配置
└── prompts/
    ├── summarize.md       # 摘要生成 system prompt
    ├── context.md         # 上下文提取 system prompt
    ├── segmentation.md    # 对话分段 system prompt
    └── ...                # 可扩展
```

**providers.json 格式**：
```json
{
  "providers": {
    "openrouter": {
      "api_type": "openai",
      "api_key_env": "OPENROUTER_API_KEY",
      "base_url": "https://openrouter.ai/api/v1",
      "default_model": "anthropic/claude-3.5-sonnet",
      "default_temperature": 0.3,
      "default_max_tokens": 4096
    },
    "gemini": {
      "api_type": "google",
      "api_key_env": "GOOGLE_API_KEY",
      "default_model": "gemini-2.5-flash",
      "default_max_tokens": 8192
    },
    "ollama": {
      "api_type": "openai",
      "base_url": "http://localhost:11434/v1",
      "default_model": "llama3.1",
      "default_max_tokens": 4096
    }
  },
  "routing": {
    "default": "openrouter",
    "long_context": "gemini",
    "image": "banana",
    "fallback_chain": ["openrouter", "gemini"]
  },
  "agent": {
    "max_iterations": 10,
    "default_thinking_level": "low"
  }
}
```

**热重载机制**：
- pi-bridge 启动时加载 `providers.json`，之后用 `fs.watch` 监听变更
- 文件变更触发重新解析，新请求使用新配置
- 也可通过 `POST /v1/config/reload` 手动触发
- Prompt 文件在每次请求时按 `prompt_id` 从磁盘读取（天然热更新）

### 决策 4：pi-bridge HTTP API 设计

**选择**：RESTful HTTP API，请求体统一格式，兼容 OpenAI Chat Completions 的消息格式。

**端点设计**：

| 端点 | 方法 | 功能 |
|------|------|------|
| `/health` | GET | 健康检查 |
| `/v1/complete` | POST | 单轮 LLM 完成 |
| `/v1/stream` | POST | 流式 LLM 完成（SSE） |
| `/v1/agent/run` | POST | Agent 循环（工具调用迭代） |
| `/v1/models` | GET | 列出可用 provider 和模型 |
| `/v1/image/generate` | POST | 图片生成 |
| `/v1/config/reload` | POST | 热重载配置 |

**统一请求格式**：
```json
{
  "provider": "openrouter",
  "model": "anthropic/claude-3.5-sonnet",
  "system_prompt": "...",
  "prompt_id": "summarize",
  "messages": [{"role": "user", "content": "..."}],
  "tools": [...],
  "temperature": 0.3,
  "max_tokens": 4096,
  "thinking_level": "low"
}
```

**字段优先级**：
- `system_prompt` 直接传入 > `prompt_id` 从文件读取 > provider 默认
- `provider` 指定 > `routing.default`
- `model` 指定 > provider 的 `default_model`

**统一响应格式**：
```json
{
  "content": "LLM 响应文本",
  "model": "anthropic/claude-3.5-sonnet",
  "provider": "openrouter",
  "usage": {
    "prompt_tokens": 500,
    "completion_tokens": 200,
    "total_tokens": 700
  },
  "tool_calls": null,
  "finish_reason": "stop"
}
```

### 决策 5：Agent 工具调用循环 — 在 pi-bridge 侧实现

**选择**：Agent loop（LLM → 工具调用 → 执行 → 返回结果 → 再次调用 LLM）在 pi-bridge 的 Node.js 侧实现，Python 侧只发送一次 `/v1/agent/run` 请求。

**理由**：
- pi-ai 原生支持工具调用和流式处理，Node.js 侧实现更自然
- 减少 Python ↔ Node.js 之间的网络往返次数
- Agent loop 的迭代在同一进程内完成，延迟更低

**工具注册方式**：
- 请求中传入 `tools` 数组（OpenAI function calling 格式）
- pi-bridge 提供内置工具执行器，也支持回调 Vault API 执行工具

**内置工具 vs 外部工具**：
| 工具 | 执行位置 | 说明 |
|------|----------|------|
| `read_file` | pi-bridge 本地 | 读取 vault_data 下的文件 |
| `write_file` | pi-bridge 本地 | 写入 vault_data 下的文件 |
| `http_request` | pi-bridge 本地 | 调用外部 API（如 Vault API） |
| 自定义工具 | 回调 Vault | Vault 注册 webhook，pi-bridge 回调执行 |

**`/v1/agent/run` 请求**：
```json
{
  "provider": "openrouter",
  "system_prompt": "...",
  "input": "请分析这段对话并分段...",
  "tools": [
    {
      "type": "function",
      "function": {
        "name": "read_file",
        "description": "读取文件内容",
        "parameters": {
          "type": "object",
          "properties": {"path": {"type": "string"}},
          "required": ["path"]
        }
      }
    }
  ],
  "max_iterations": 10,
  "vault_data_path": "/data/vault"
}
```

**响应**：
```json
{
  "status": "completed",
  "output": "分段结果...",
  "steps": [
    {"iteration": 0, "tool_calls": [{"name": "read_file", "args": {"path": "..."}}], "usage": {...}},
    {"iteration": 1, "tool_calls": [], "usage": {...}}
  ],
  "total_usage": {"prompt_tokens": 2000, "completion_tokens": 500}
}
```

### 决策 6：Vault 侧 PiBridgeClient — 极简 HTTP 客户端

**选择**：Vault 中新建 `hemory_vault/llm/` 子域，只包含 HTTP 客户端和数据模型。

**理由**：
- LLM 逻辑全部委托给 pi-bridge，Python 侧不需要 openai SDK
- 客户端仅做 HTTP 请求/响应序列化，极轻量
- 保持 Vault Python 依赖链精简

**模块结构**：
```
vault/src/hemory_vault/llm/
├── __init__.py
├── client.py       # PiBridgeClient — httpx 异步 HTTP 客户端
├── models.py       # LLMResponse, AgentResult, ImageResult 数据模型
└── process.py      # PiBridgeProcess — 子进程生命周期管理（本地开发用）
```

**PiBridgeClient API**：
```python
class PiBridgeClient:
    async def complete(self, messages, *, system_prompt=None, prompt_id=None,
                       provider=None, model=None, ...) -> LLMResponse

    async def stream(self, messages, *, ...) -> AsyncIterator[str]

    async def agent_run(self, input, *, system_prompt=None, prompt_id=None,
                        tools=None, ...) -> AgentResult

    async def generate_image(self, prompt, *, ...) -> ImageResult

    async def health_check(self) -> bool
```

### 决策 7：summarize 模块迁移策略

**选择**：渐进迁移，保留 `SummarizeEngine` 接口不变，底层从 OpenAI SDK 切换到 PiBridgeClient。

**理由**：
- `SummarizeEngine` 被 `ingest/chain.py` 的后处理链调用，接口稳定不应破坏
- Prompt 从 Python 代码中的常量迁移到 `.pi-bridge/prompts/summarize.md` 和 `context.md`
- 迁移后 `openai` 依赖可从 `vault/pyproject.toml` 移除

**变更点**：
- `_get_client()` → 不再创建 OpenAI 客户端
- `_call_llm()` → 改为 `await self._pi_client.complete(messages, prompt_id="summarize")`
- `SUMMARY_SYSTEM_PROMPT` / `CONTEXT_SYSTEM_PROMPT` → 迁移到 `prompts/summarize.md` / `prompts/context.md`

### 决策 8：Orchestrator LLM 步骤 — Vault 侧直接执行

**选择**：LLM 类型的步骤（`conversation_segmentation`、`llm_process` 等）可以在 Vault 侧直接通过 pi-bridge 执行，不需要外部 Worker。

**理由**：
- LLM 调用是 I/O 密集型（等待 API 响应），不占用 GPU/CPU 资源
- Vault 侧执行消除了 Worker 对 LLM 配置和 API key 的依赖
- 保持 Worker 专注于计算密集型任务（ASR、声纹）

**实现**：
- 在 `profiles.py` 中标记 LLM 步骤 `execution: "vault"`
- Orchestrator scheduler 检测到 vault 执行的步骤时，直接调用 PiBridgeClient 而不是等 Worker lease
- 步骤完成后正常触发 DAG 下游

**保留 Worker 执行的可能性**：
- 步骤配置中 `execution` 可选 `"vault"` 或 `"worker"`
- Worker 如果也需要调 LLM（如对话分段），可通过自己的 pi-bridge 实例或代理 Vault 的 pi-bridge

### 决策 9：Docker 部署 — pi-bridge 作为 compose 服务

**选择**：`pi-bridge` 作为 Docker Compose 中的独立服务，与 vault 同网络。

**Dockerfile**：
```dockerfile
FROM node:20-slim
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --production
COPY server.mjs ./
EXPOSE 3100
CMD ["node", "server.mjs"]
```

**Compose 配置**：
```yaml
services:
  pi-bridge:
    build:
      context: ./pi-bridge
    ports:
      - "${PI_BRIDGE_PORT:-3100}:3100"
    volumes:
      - ${VAULT_DATA_PATH:-~/.hemory/vault}:/data/vault:ro
    environment:
      - PI_BRIDGE_CONFIG_DIR=/data/vault/.pi-bridge
      - PI_BRIDGE_PORT=3100
      - OPENROUTER_API_KEY=${OPENROUTER_API_KEY}
      - GOOGLE_API_KEY=${GOOGLE_API_KEY:-}
      - BANANA_API_KEY=${BANANA_API_KEY:-}
    restart: unless-stopped
    healthcheck:
      test: ["CMD", "node", "-e", "fetch('http://localhost:3100/health').then(r => process.exit(r.ok ? 0 : 1))"]
      interval: 10s
      timeout: 5s
      retries: 3

  vault:
    # ... 现有配置
    depends_on:
      pi-bridge:
        condition: service_healthy
    environment:
      - HEMORY_VAULT_PI_BRIDGE_URL=http://pi-bridge:3100
```

### 决策 10：本地开发 — Vault 自动拉起 pi-bridge 子进程

**选择**：Vault 启动时检测 pi-bridge 是否可达，不可达则作为子进程启动。

**实现**：
```python
class PiBridgeProcess:
    async def ensure_running(self):
        """检测或启动 pi-bridge"""
        if await self._health_check():
            return  # 已运行（Docker 模式）

        # 本地模式：启动子进程
        self._proc = await asyncio.create_subprocess_exec(
            "node", str(self._server_path),
            env={**os.environ, "PI_BRIDGE_CONFIG_DIR": str(self._config_dir)},
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
        )
        await self._wait_healthy(timeout=10)
```

**生命周期**：
- Vault `lifespan` 事件启动时调用 `ensure_running()`
- Vault 关闭时 `SIGTERM` 子进程
- 子进程崩溃时自动重启（最多 3 次，间隔 2s）

## Risks / Trade-offs

| 风险 | 严重度 | 缓解措施 |
|------|--------|----------|
| Node.js 依赖引入 | 中 | Docker 模式下用户无感；本地开发需要 Node.js >= 20，大多数开发者已有 |
| pi-ai 版本更新 | 低 | `package-lock.json` 锁定版本，定期评估升级 |
| pi-bridge 崩溃 | 中 | 健康检查 + 自动重启；LLM 调用失败不影响 Vault 核心功能（数据摄入、存储） |
| HTTP 调用延迟 | 低 | localhost 回环 ~1ms，相比 LLM API 调用延迟（100ms-10s）可忽略 |
| API key 安全 | 高 | key 仅通过环境变量注入，`providers.json` 中只存引用名 `api_key_env`；不落盘、不日志 |
| Prompt 文件被意外修改 | 低 | 文件有默认值，缺失时用内置 fallback；可加文件权限保护 |

## Migration Plan

1. **Phase 1**：新建 `pi-bridge/` 目录，实现 HTTP server + `/v1/complete` + `/v1/stream` 端点
2. **Phase 2**：新建 `vault/src/hemory_vault/llm/`，实现 PiBridgeClient + PiBridgeProcess
3. **Phase 3**：迁移 `summarize/services.py` 到 PiBridgeClient，Prompt 外置
4. **Phase 4**：实现 `/v1/agent/run` 端点，支持工具调用循环
5. **Phase 5**：Orchestrator 注册 LLM 步骤类型，实现 Vault 侧执行
6. **Phase 6**：实现 `/v1/image/generate`，接入 Banana API
7. **Phase 7**：Docker Compose 集成，发布

**回滚策略**：
- `summarize/services.py` 保留 `_call_llm_legacy()` 方法，通过配置 `use_pi_bridge=false` 回退到 OpenAI SDK 直调
- Vault 配置 `pi_bridge_url = ""` 时禁用 pi-bridge，使用 legacy 路径

## Open Questions

1. Worker 是否也需要独立的 pi-bridge 实例？还是通过 Vault 代理 LLM 调用？（倾向后者，简化部署）
2. 是否需要 LLM 调用的审计日志（token 用量、成本追踪、prompt 内容）？
3. 图片生成的 Banana API 格式是否稳定？是否需要支持其他图片生成 provider（如 Replicate、Together.ai）？
4. pi-ai 升级到新版本时的兼容性测试策略？

## 补充决策（2026-03-02）

### 决策 11：Model Tier 路由 — 逻辑层级到物理模型的映射

**选择**：在 `providers.json` 的 `routing.model_tiers` 中定义逻辑模型层级（如 `cheap_1m`、`sota_1m`），每个层级为各 provider 指定具体模型 ID。

**理由**：
- 业务代码只关心"需要什么级别的模型"（便宜大上下文 / SOTA 大上下文），不关心具体模型名
- 同一 tier 在不同 provider 上可能对应不同模型（如 `cheap_1m` 在 Google 是 `gemini-3-flash-preview`，在 OpenRouter 是 `google/gemini-3-flash-preview`）
- Fallback 切换 provider 时自动解析对应模型，无需业务代码处理

**当前层级定义**：

| 层级 | 用途 | Google | OpenRouter |
|------|------|--------|------------|
| `cheap_1m` | 预处理、AI 分段等批量任务 | `gemini-3-flash-preview` | `google/gemini-3-flash-preview` |
| `sota_1m` | 高质量摘要、复杂推理 | `gemini-3.1-pro-preview` | `google/gemini-3.1-pro-preview` |
| （default） | 未指定 tier 时使用 | `gemini-2.0-flash` | `google/gemini-2.0-flash-001` |

**解析优先级**：`body.model` > `body.model_tier` 解析 > `provider.default_model`

### 决策 12：AI 对话分段 — SRT → LLM → ai_split.json

**选择**：新增 `timeline/ai_split.py` 模块，读取当天 SRT，通过 PiBridgeClient 调用 LLM，生成结构化分段 JSON 并缓存到 timeline 目录。

**理由**：
- 复用现有 SRT → LLM 管线（pi-bridge + PiBridgeClient），不引入新依赖
- 分段结果以 `{MMDD}.ai_split.json` 持久化，避免重复调用 LLM
- 使用 `model_tier="cheap_1m"` 控制成本

**数据流**：
```
iOS 点击"AI分段" → POST /timeline/{date}/ai-split
  → Vault 读取 {date}.srt
  → PiBridgeClient.complete(prompt_id="auto_split_timeline", model_tier="cheap_1m")
  → LLM 返回 JSON（segments with title/summary/category/key_topics）
  → 验证 + 持久化为 {MMDD}.ai_split.json
  → 返回给 iOS 渲染叠加层
```

**分段类别系统**：Meeting（会议/对话）、Media（媒体/娱乐）、Daily（日常活动）、Fragment（碎片）。

**缓存策略**：首次调用生成 + 缓存，后续请求直接返回缓存。支持 `force=true` 强制重新生成。SRT 更新时间晚于缓存时间时自动重新生成。

### 决策 13：HTTP 代理支持

**选择**：通过标准环境变量 `HTTP_PROXY` / `HTTPS_PROXY` 配置代理，pi-ai 的 `undici.EnvHttpProxyAgent` 自动处理。

**理由**：
- 中国大陆访问 Google/OpenRouter API 需要代理
- undici 原生支持 `EnvHttpProxyAgent`，无需代码改动
- Docker 部署通过 docker-compose.yml 环境变量透传
