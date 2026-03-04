# pi-mono 调研报告

> 项目: badlogic/pi-mono (v0.55.3, 2026-02-27)
> npm: @mariozechner/pi-coding-agent, @mariozechner/pi-ai, @mariozechner/pi-agent-core
> 18K+ stars, TypeScript, MIT License
> Node.js >= 20.0.0

---

## 1. RPC 模式 — 完整使用方法

### 1.1 启动命令

```bash
pi --mode rpc [options]
# 常用 options:
#   --provider <name>     设置 LLM provider (anthropic, openai, google, etc.)
#   --model <pattern>     模型 ID，支持 provider/id 格式
#   --no-session          禁用会话持久化
#   --session-dir <path>  自定义会话存储目录
```

### 1.2 协议

- **传输方式**: JSON over stdin/stdout（JSON Lines，每行一个 JSON 对象）
- **不是** HTTP/WebSocket/JSON-RPC，而是基于进程 stdin/stdout 的管道协议
- **命令** → stdin 发送 JSON 对象
- **响应** ← stdout 接收 `type: "response"` JSON 对象
- **事件** ← stdout 异步流式推送 agent 事件

### 1.3 核心命令

#### 发送 prompt（LLM completion）
```json
{"id": "req-1", "type": "prompt", "message": "Hello, world!"}
```

#### 带图片的 prompt
```json
{"type": "prompt", "message": "What's in this image?", "images": [{"type": "image", "data": "base64-data", "mimeType": "image/png"}]}
```

#### 流式中断（steer）
```json
{"type": "steer", "message": "Stop and do this instead"}
```

#### 排队后续（follow_up）
```json
{"type": "follow_up", "message": "After you're done, also do this"}
```

#### 中止
```json
{"type": "abort"}
```

#### 切换模型
```json
{"type": "set_model", "provider": "anthropic", "modelId": "claude-sonnet-4-20250514"}
```

#### 设置 thinking level
```json
{"type": "set_thinking_level", "level": "high"}
```
levels: `"off"`, `"minimal"`, `"low"`, `"medium"`, `"high"`, `"xhigh"`

#### 执行 bash 命令（结果加入 LLM 上下文）
```json
{"type": "bash", "command": "ls -la"}
```

### 1.4 事件格式（stdout 异步推送）

| 事件类型 | 说明 |
|---------|------|
| `agent_start` | agent 开始处理 |
| `agent_end` | agent 完成（含所有生成的消息） |
| `message_update` | 流式输出（text/thinking/toolcall 增量） |
| `tool_execution_start/update/end` | 工具执行 |
| `auto_compaction_start/end` | 自动压缩 |

#### 流式文本示例
```json
{"type":"message_update","message":{...},"assistantMessageEvent":{"type":"text_delta","contentIndex":0,"delta":"Hello"}}
{"type":"message_update","message":{...},"assistantMessageEvent":{"type":"text_delta","contentIndex":0,"delta":" world"}}
```

### 1.5 Python RPC 客户端示例

```python
import subprocess, json

proc = subprocess.Popen(
    ["pi", "--mode", "rpc", "--no-session"],
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
    text=True
)

def send(cmd):
    proc.stdin.write(json.dumps(cmd) + "\n")
    proc.stdin.flush()

def read_events():
    for line in proc.stdout:
        yield json.loads(line)

send({"type": "prompt", "message": "Hello!"})

for event in read_events():
    if event.get("type") == "message_update":
        delta = event.get("assistantMessageEvent", {})
        if delta.get("type") == "text_delta":
            print(delta["delta"], end="", flush=True)
    if event.get("type") == "agent_end":
        print()
        break
```

---

## 2. 配置注入方式汇总

### 2.1 API Key 注入

**优先级（高→低）：**
1. Runtime override: `authStorage.setRuntimeApiKey("anthropic", "sk-xxx")`
2. `auth.json` 文件（存储 API key 或 OAuth token）
3. 环境变量: `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `GOOGLE_API_KEY`, etc.
4. Fallback resolver（自定义 provider keys from `models.json`）

**RPC 模式下**: 通过 CLI 参数 `--provider` + 环境变量注入 API key 最简单

### 2.2 Provider/Model 配置

- **CLI 参数**: `--provider anthropic --model claude-sonnet-4-20250514`
- **RPC 命令动态切换**: `{"type": "set_model", "provider": "anthropic", "modelId": "..."}`
- **自定义模型**: `~/.pi/agent/models.json` 文件
- **SDK 代码**: `getModel('anthropic', 'claude-sonnet-4-20250514')`

### 2.3 配置文件

- **全局配置目录**: `~/.pi/agent/`
  - `settings.json` — 全局设置
  - `auth.json` — API key 和 OAuth 凭证
  - `models.json` — 自定义模型定义
  - `extensions/` — 全局扩展
  - `skills/` — 全局技能
  - `prompts/` — 全局 prompt 模板
- **项目级配置**: `<cwd>/.pi/`
  - `settings.json` — 项目设置（覆盖全局）
  - `extensions/`, `skills/`, `prompts/`

### 2.4 Settings 结构

```json
{
  "compaction": { "enabled": true },
  "retry": { "enabled": true, "maxRetries": 3 }
}
```

- **不支持热重载**：修改 settings.json 后需重启 agent
- SDK 模式可通过 `SettingsManager.inMemory()` 完全在内存中管理

---

## 3. Prompt 管理

### 3.1 System Prompt

**RPC 模式**: 由 pi 默认的 system prompt 管理，无直接 RPC 命令修改
**SDK 模式**:
```typescript
const loader = new DefaultResourceLoader({
  systemPromptOverride: () => "You are a helpful assistant.",
});
await loader.reload();
const { session } = await createAgentSession({ resourceLoader: loader });
```

### 3.2 Context Files（AGENTS.md）

- pi 自动从 `cwd` 向上遍历加载 `AGENTS.md` 文件
- 全局: `~/.pi/agent/AGENTS.md`
- 这些文件的内容被注入到 system prompt 中
- SDK 中可通过 `agentsFilesOverride` 覆盖

### 3.3 Prompt Templates（斜杠命令）

- 放在 `.pi/prompts/` 或 `~/.pi/agent/prompts/` 目录下的 `.md` 文件
- 通过 `/template-name` 触发
- RPC 中通过 `prompt` 命令发送 `/template-name` 即可

### 3.4 Skills

- 放在 `.pi/skills/` 或 `~/.pi/agent/skills/` 目录
- 通过 `/skill:name` 触发
- 包含 `SKILL.md` 描述文件

### 3.5 Extensions

- TypeScript 文件，放在 `.pi/extensions/` 目录
- 可注册自定义工具、命令、事件处理器
- 通过 `pi.registerTool()`, `pi.registerCommand()`, `pi.on()` 等 API

---

## 4. 部署方式

### 4.1 npx 运行

```bash
npx @mariozechner/pi-coding-agent --mode rpc --no-session
# 或全局安装后:
npm install -g @mariozechner/pi-coding-agent
pi --mode rpc --no-session
```

### 4.2 独立二进制

提供预编译二进制，无需 Node.js:
- `pi-darwin-arm64.tar.gz` (macOS Apple Silicon)
- `pi-darwin-x64.tar.gz` (macOS Intel)
- `pi-linux-x64.tar.gz`
- `pi-linux-arm64.tar.gz`

### 4.3 Docker

pi-mono 官方 **没有提供 Dockerfile**。需自建：

```dockerfile
FROM node:20-slim
RUN npm install -g @mariozechner/pi-coding-agent
# 或下载独立二进制
ENTRYPOINT ["pi", "--mode", "rpc", "--no-session"]
```

### 4.4 Node.js 版本

- 要求: **Node.js >= 20.0.0**

### 4.5 最小依赖

- `@mariozechner/pi-ai` — 仅 LLM API（stream/complete），**不含 agent 功能**
  - 适合只需要 LLM completion 的场景
  - 2 个依赖，极轻量
- `@mariozechner/pi-agent-core` — agent 运行时（工具调用、状态管理）
- `@mariozechner/pi-coding-agent` — 完整 coding agent（包含 RPC 模式和 SDK）
  - 需要完整 agent + 工具 + session 管理时用这个

---

## 5. SDK 编程式用法

### 5.1 @mariozechner/pi-ai（纯 LLM API）

```typescript
import { getModel, stream, complete, Context, Tool, Type } from '@mariozechner/pi-ai';

// 获取模型
const model = getModel('anthropic', 'claude-sonnet-4-20250514');

// 定义工具
const tools: Tool[] = [{
  name: 'get_time',
  description: 'Get current time',
  parameters: Type.Object({
    timezone: Type.Optional(Type.String())
  })
}];

// 构建上下文
const context: Context = {
  systemPrompt: 'You are a helpful assistant.',
  messages: [{ role: 'user', content: 'Hello' }],
  tools
};

// 流式调用
const s = stream(model, context, { apiKey: process.env.ANTHROPIC_API_KEY });
for await (const event of s) {
  if (event.type === 'text_delta') {
    process.stdout.write(event.delta);
  }
}
const finalMessage = await s.result();

// 非流式调用
const response = await complete(model, context, { apiKey: process.env.ANTHROPIC_API_KEY });
```

### 5.2 @mariozechner/pi-coding-agent（完整 Agent SDK）

```typescript
import {
  createAgentSession, AuthStorage, ModelRegistry, SessionManager
} from '@mariozechner/pi-coding-agent';

const authStorage = AuthStorage.create();
authStorage.setRuntimeApiKey('anthropic', process.env.ANTHROPIC_API_KEY);
const modelRegistry = new ModelRegistry(authStorage);

const { session } = await createAgentSession({
  sessionManager: SessionManager.inMemory(),
  authStorage,
  modelRegistry,
});

session.subscribe((event) => {
  if (event.type === 'message_update' && event.assistantMessageEvent.type === 'text_delta') {
    process.stdout.write(event.assistantMessageEvent.delta);
  }
});

await session.prompt("What files are in the current directory?");
```

### 5.3 API Key 通过 SDK 注入

```typescript
// 方式 1: 环境变量（自动检测）
// ANTHROPIC_API_KEY=sk-xxx

// 方式 2: Runtime override（不持久化）
authStorage.setRuntimeApiKey('anthropic', 'sk-xxx');

// 方式 3: 自定义 auth.json 路径
const customAuth = AuthStorage.create('/my/app/auth.json');

// 方式 4: stream/complete 直接传入
const response = await complete(model, context, { apiKey: 'sk-xxx' });
```

---

## 6. 从 Python 后端嵌入的推荐方案

### 方案 A: Subprocess RPC（推荐 — 最简单最稳定）

```python
import subprocess, json, asyncio

class PiAgent:
    def __init__(self, provider="anthropic", model=None):
        cmd = ["pi", "--mode", "rpc", "--no-session", "--provider", provider]
        if model:
            cmd.extend(["--model", model])
        self.proc = subprocess.Popen(
            cmd,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            text=True,
            env={**os.environ}  # API key 通过环境变量注入
        )

    def send(self, cmd):
        self.proc.stdin.write(json.dumps(cmd) + "\n")
        self.proc.stdin.flush()

    def prompt(self, message):
        self.send({"type": "prompt", "message": message})
        result_text = ""
        for line in self.proc.stdout:
            event = json.loads(line)
            if event.get("type") == "message_update":
                delta = event.get("assistantMessageEvent", {})
                if delta.get("type") == "text_delta":
                    result_text += delta["delta"]
            if event.get("type") == "agent_end":
                return result_text, event.get("messages", [])
        return result_text, []

    def set_model(self, provider, model_id):
        self.send({"type": "set_model", "provider": provider, "modelId": model_id})

    def close(self):
        self.proc.terminate()
```

**优点**: 进程隔离、语言无关、无需 Node.js SDK 集成
**缺点**: 进程启动开销（~1-2s），无法自定义 system prompt（除非通过 AGENTS.md 文件）

### 方案 B: 自建 Node.js HTTP Wrapper（更灵活）

如果 RPC stdin/stdout 管道不够灵活（例如需要 HTTP API），可以写一个极简 Node.js HTTP server 包装 pi-ai：

```typescript
// pi-server.mjs
import { getModel, stream, complete } from '@mariozechner/pi-ai';
import { createServer } from 'http';

const server = createServer(async (req, res) => {
  if (req.method === 'POST' && req.url === '/complete') {
    const body = await readBody(req);
    const { provider, model: modelId, messages, systemPrompt, apiKey } = JSON.parse(body);

    const model = getModel(provider, modelId);
    if (!model) {
      res.writeHead(404);
      res.end(JSON.stringify({ error: 'Model not found' }));
      return;
    }

    const context = { systemPrompt, messages };
    const response = await complete(model, context, { apiKey });

    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify(response));
  }
});

server.listen(3100, () => console.log('pi-server on :3100'));

function readBody(req) {
  return new Promise((resolve) => {
    let data = '';
    req.on('data', chunk => data += chunk);
    req.on('end', () => resolve(data));
  });
}
```

**优点**: HTTP API，可自定义 system prompt，可灵活控制 context
**缺点**: 需要维护 Node.js 进程，需要写 HTTP wrapper

### 方案 C: 直接用 pi-ai（最灵活，但依赖 Node.js）

只用 `@mariozechner/pi-ai`，不用 coding-agent。适合只需要 LLM completion + tool calling 的场景。

```bash
npm install @mariozechner/pi-ai
```

用法同 5.1 节。这是最轻量的方案，只有 2 个依赖。

---

## 7. 关键发现和注意事项

1. **RPC 是 stdin/stdout 管道协议**，不是 HTTP。要从 Python 调用需要 `subprocess.Popen`
2. **System prompt 在 RPC 模式下不能动态修改**——它在启动时由 AGENTS.md 和默认 prompt 组合。要自定义 system prompt，需要用 SDK 模式或在项目 `.pi/` 目录放 AGENTS.md
3. **API key 最简单的注入方式是环境变量**（`ANTHROPIC_API_KEY` 等）
4. **pi-ai 可以独立使用**，无需 coding-agent，适合只需要 LLM API 的场景
5. **Node.js >= 20** 是硬性要求
6. **没有官方 Docker 镜像**，但可以用 standalone 二进制或 npm 自建
7. **模型可在 RPC 运行中动态切换**（`set_model` 命令）
8. **支持所有主流 provider**: Anthropic, OpenAI, Google, Mistral, Groq, xAI, Bedrock, Vertex 等
