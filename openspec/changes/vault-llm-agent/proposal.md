## Why

当前 Vault 的 LLM 能力仅限于硬编码的 OpenAI SDK 调用（`summarize/services.py`），只支持单一 provider、单一模型、同步单轮调用、无工具调用、无 agent 推理能力。这导致：

1. **Provider 锁定**：只能用 OpenRouter + 一个模型，无法利用 Gemini 1M 上下文处理长录音、无法接入本地 Ollama。
2. **缺乏 Agent 能力**：Orchestrator 的 `conversation_segmentation` 步骤已在 DAG 中注册（provider: `openrouter_llm`），但没有通用的 LLM 执行层来支撑它及未来的 LLM 步骤。
3. **无法做复杂推理**：当前的 LLM 调用是单轮 prompt→response，无法迭代推理、调用工具、读取上下文后再决策。
4. **图片生成空白**：没有图片生成能力（如为会话生成可视化摘要图）。
5. **LLM/Prompt 配置僵硬**：模型、provider、prompt 都硬编码在 Python 代码中，每次变更需要改代码重新部署。

本 change 引入 **pi-mono 的 pi-ai 模块**作为统一的 LLM/Agent 执行层，以内嵌微服务形式集成到 Vault 部署包中，所有 LLM 和 Agent 调用统一通过它进行。

## What Changes

### 1. 架构：pi-bridge 内嵌微服务

在 Vault 部署包中内嵌一个基于 `@mariozechner/pi-ai` 的 Node.js HTTP 微服务（`pi-bridge`），随 Vault 启动时自动拉起。

```
┌─────────────────────────────────────────────────────┐
│                 Vault 部署包                          │
│                                                      │
│  ┌──────────────────┐    ┌────────────────────────┐ │
│  │  Vault (Python)   │    │  pi-bridge (Node.js)   │ │
│  │  FastAPI :8034    │──→│  HTTP :3100             │ │
│  │                   │    │  @mariozechner/pi-ai    │ │
│  │  summarize/       │    │                        │ │
│  │  orchestrator/    │    │  /v1/complete           │ │
│  │  llm/client.py   │    │  /v1/stream             │ │
│  │                   │    │  /v1/agent/run          │ │
│  └──────────────────┘    │  /v1/models             │ │
│                           │  /v1/image/generate     │ │
│                           │                        │ │
│                           │  配置热重载:            │ │
│                           │  config/providers.json  │ │
│                           │  config/prompts/        │ │
│                           └────────────────────────┘ │
└─────────────────────────────────────────────────────┘
         │                           │
         ▼                           ▼
    Client (iOS)              LLM Providers
                         ┌──────────────────────┐
                         │ OpenRouter / Anthropic│
                         │ Google Gemini (1M)    │
                         │ Ollama (本地)         │
                         │ Banana (图片)         │
                         │ ...20+ providers      │
                         └──────────────────────┘
```

### 2. pi-bridge 微服务设计

基于 `@mariozechner/pi-ai` 构建的极简 HTTP server（约 300 行 TypeScript），提供：

| 端点 | 功能 |
|------|------|
| `POST /v1/complete` | 单轮 LLM 完成（替代当前 OpenAI SDK 直调） |
| `POST /v1/stream` | 流式 LLM 完成（SSE） |
| `POST /v1/agent/run` | Agent 循环执行（带工具调用，迭代直到完成） |
| `GET  /v1/models` | 列出可用 provider 和模型 |
| `POST /v1/image/generate` | 图片生成（Banana 等） |
| `POST /v1/config/reload` | 热重载配置 |

**请求格式**（统一）：
```json
{
  "provider": "anthropic",
  "model": "claude-sonnet-4-20250514",
  "system_prompt": "你是会议摘要助手...",
  "messages": [{"role": "user", "content": "..."}],
  "tools": [...],
  "temperature": 0.3,
  "max_tokens": 4096
}
```

**为什么用 pi-ai 而不是 pi-coding-agent 的 RPC 模式**：
- RPC 模式是 stdin/stdout 管道协议，不适合多并发场景
- RPC 模式无法动态传入 system prompt
- pi-ai 是纯 LLM API 层（2 个依赖，极轻量），提供 `getModel()`、`stream()`、`complete()`，支持 20+ provider

### 3. 配置外置与热重载

**核心设计原则**：LLM 配置和 prompt 配置经常变更，必须外置、可热重载、不需要重新部署。

```
vault_data_path/
└── .pi-bridge/
    ├── providers.json       ← Provider 配置（API key、模型、参数）
    ├── prompts/
    │   ├── summarize.md     ← 摘要生成 prompt
    │   ├── context.md       ← 上下文生成 prompt
    │   ├── segmentation.md  ← 对话分段 prompt
    │   └── custom/          ← 用户自定义 prompt
    └── tools/
        └── builtin.json     ← 内置工具定义
```

**providers.json 示例**：
```json
{
  "providers": {
    "openrouter": {
      "api_key_env": "OPENROUTER_API_KEY",
      "default_model": "anthropic/claude-3.5-sonnet"
    },
    "gemini": {
      "api_key_env": "GOOGLE_API_KEY",
      "default_model": "gemini-2.5-flash"
    },
    "ollama": {
      "base_url": "http://localhost:11434",
      "default_model": "llama3.1"
    },
    "banana": {
      "api_key_env": "BANANA_API_KEY",
      "default_model": "sdxl"
    }
  },
  "routing": {
    "default": "openrouter",
    "long_context": "gemini",
    "image": "banana",
    "fallback_chain": ["openrouter", "gemini", "ollama"]
  }
}
```

**热重载**：
- pi-bridge 监听 `providers.json` 文件变更（fs.watch），自动重载
- 也可通过 `POST /v1/config/reload` 手动触发
- Prompt 文件按需读取，天然支持热更新

### 4. Vault 侧 LLM 客户端

在 Vault 中新建 `hemory_vault/llm/` 子域，只包含一个轻量 HTTP 客户端，所有 LLM 逻辑都委托给 pi-bridge：

```python
# hemory_vault/llm/client.py
class PiBridgeClient:
    """所有 LLM/Agent 调用统一入口"""

    async def complete(self, messages, *, system_prompt, provider=None, model=None, ...) -> LLMResponse:
        """单轮 LLM 完成"""

    async def stream(self, messages, *, system_prompt, ...) -> AsyncIterator[str]:
        """流式 LLM 完成"""

    async def agent_run(self, input, *, system_prompt, tools, ...) -> AgentResult:
        """Agent 循环执行（工具调用 + 迭代推理）"""

    async def generate_image(self, prompt, ...) -> ImageResult:
        """图片生成"""
```

### 5. 现有 summarize 模块迁移

将 `summarize/services.py` 中的 OpenAI SDK 直调替换为 `PiBridgeClient.complete()`，prompt 从文件读取。

### 6. Orchestrator LLM 步骤

在 `profiles.py` 注册新步骤类型，LLM 步骤可在 Vault 侧通过 pi-bridge 直接执行：
- `conversation_segmentation`（已注册）→ 接入 pi-bridge
- `llm_process`：通用 LLM 处理
- `content_enrichment`：内容增强
- `image_generation`：图片生成

### 7. 部署与启动

**Docker Compose**（生产环境）：
```yaml
services:
  vault:
    # ... 现有 vault 配置
    depends_on:
      - pi-bridge

  pi-bridge:
    build:
      context: ./pi-bridge
    ports:
      - "3100:3100"
    volumes:
      - ${VAULT_DATA_PATH:-~/.hemory/vault}:/data/vault:ro
    environment:
      - PI_BRIDGE_CONFIG_DIR=/data/vault/.pi-bridge
      - OPENROUTER_API_KEY=${OPENROUTER_API_KEY}
      - GOOGLE_API_KEY=${GOOGLE_API_KEY}
    restart: unless-stopped
```

**本地开发（Vault 启动时自动拉起）**：
```python
# hemory_vault/llm/process.py
class PiBridgeProcess:
    """管理 pi-bridge Node.js 进程的生命周期"""
    async def start(self): ...   # 启动 node pi-bridge/server.mjs
    async def stop(self): ...    # 优雅关闭
    async def health_check(self): ...
```

Vault 启动时检测 pi-bridge 是否已运行（Docker 模式），若未运行则作为子进程启动（本地开发模式）。

## Capabilities

### New Capabilities
- `local/vault/inf_pi-bridge`: pi-bridge 微服务 — Node.js HTTP server 基于 pi-ai，多 provider 路由、配置热重载、prompt 文件管理
- `local/vault/app_llm-client`: Vault LLM 客户端 — PiBridgeClient HTTP 客户端，统一所有 LLM/Agent 调用入口
- `domain/agent/llm-orchestration`: 跨端 LLM 编排 — Orchestrator LLM 步骤类型定义、Vault 侧 LLM 步骤执行

### Modified Capabilities
- `spec.local.vault.dom_summarize`: 底层 LLM 调用从 OpenAI SDK 直调迁移到 PiBridgeClient，prompt 从外置文件读取
- `spec.arch.vault`: 技术栈新增 pi-bridge 内嵌微服务依赖，`llm/` 子域加入 DDD 划分，部署包含 Node.js 组件

## Impact

**新增代码**：
- `pi-bridge/` — 新顶级目录（Node.js 微服务）
  - `server.mjs`: HTTP server（~300 行）
  - `package.json`: 依赖 `@mariozechner/pi-ai`
  - `Dockerfile`: Node.js 20 slim 镜像
- `vault/src/hemory_vault/llm/` — 新子域
  - `client.py`: PiBridgeClient（HTTP 客户端）
  - `process.py`: PiBridgeProcess（进程管理，本地开发用）
  - `models.py`: LLMResponse, AgentResult 等数据模型

**修改代码**：
- `vault/src/hemory_vault/config.py`: 新增 `pi_bridge_url` 配置
- `vault/src/hemory_vault/summarize/services.py`: 替换 OpenAI SDK 为 PiBridgeClient
- `vault/src/hemory_vault/orchestrator/profiles.py`: 注册新 LLM 步骤类型
- `docker-compose.yml`: 新增 `pi-bridge` 服务
- `vault/src/hemory_vault/cli.py`: 启动时自动拉起 pi-bridge（本地模式）

**配置文件**：
- `vault_data_path/.pi-bridge/providers.json`: Provider 配置
- `vault_data_path/.pi-bridge/prompts/*.md`: Prompt 模板

**依赖**：
- Vault（Python）侧：无新依赖（httpx 已有）
- pi-bridge（Node.js）侧：`@mariozechner/pi-ai`（极轻量，2 个依赖）
- Docker：新增 `node:20-slim` 基础镜像
- 本地开发：需要 Node.js >= 20

## Risks

1. **跨语言进程管理**：Python 管理 Node.js 子进程增加运维复杂度。缓解：Docker 模式下由 compose 管理，本地模式提供 health check + 自动重启。
2. **HTTP 调用延迟**：多了一跳网络开销（~1-2ms localhost）。缓解：本地回环，延迟可忽略；LLM 调用本身延迟远大于此。
3. **pi-ai 版本更新风险**：pi-mono 迭代快（当前 v0.55.3）。缓解：锁定版本号，定期评估升级。
4. **配置安全**：API key 通过环境变量注入，不写入配置文件。`providers.json` 中只存 `api_key_env` 引用名。
