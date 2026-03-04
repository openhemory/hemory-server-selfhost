# spec.local.vault.app_llm-client

> Vault LLM 客户端 — PiBridgeClient HTTP 客户端，统一所有 LLM/Agent 调用入口，管理 pi-bridge 进程生命周期

## ADDED Requirements

### Requirement: PiBridgeClient 统一调用接口
vault SHALL 通过 PiBridgeClient 发起所有 LLM 和 Agent 调用，MUST NOT 直接使用 openai SDK 或其他 LLM SDK。

#### Scenario: 单轮 LLM 完成
- **WHEN** vault 业务代码需要调用 LLM 生成文本（如摘要、上下文）
- **THEN** MUST 通过 `PiBridgeClient.complete()` 发起请求，传入 messages、system_prompt（或 prompt_id）、可选的 provider/model/model_tier

#### Scenario: model_tier 参数
- **WHEN** 调用 `PiBridgeClient.complete()` 时传入 `model_tier`（如 `"cheap_1m"`、`"sota_1m"`）
- **THEN** MUST 将 `model_tier` 字段传递给 pi-bridge 请求体，由 pi-bridge 解析为对应 provider 的具体模型
- **THEN** `model_tier` 与 `model` 互斥使用时，`model` 优先

#### Scenario: AI 分段调用
- **WHEN** vault 业务代码需要对 SRT 进行 AI 对话分段
- **THEN** MUST 通过 `PiBridgeClient.complete()` 发起请求，使用 `prompt_id="auto_split_timeline"` 和 `model_tier="cheap_1m"`

#### Scenario: 流式 LLM 完成
- **WHEN** vault 业务代码需要流式接收 LLM 输出
- **THEN** MUST 通过 `PiBridgeClient.stream()` 发起请求，返回 AsyncIterator[str]

#### Scenario: Agent 循环执行
- **WHEN** vault 业务代码需要 LLM 迭代推理并调用工具
- **THEN** MUST 通过 `PiBridgeClient.agent_run()` 发起请求，传入 input、system_prompt、tools 定义、max_iterations

#### Scenario: 图片生成
- **WHEN** vault 业务代码需要生成图片
- **THEN** MUST 通过 `PiBridgeClient.generate_image()` 发起请求，传入 prompt、width、height

#### Scenario: 长上下文调用
- **WHEN** vault 业务代码需要处理超长文本（如多小时录音的 SRT）
- **THEN** MUST 通过 `PiBridgeClient.complete()` 并指定 `provider` 为配置中的 `routing.long_context` provider

### Requirement: 连接管理
PiBridgeClient SHALL 管理与 pi-bridge 的 HTTP 连接。

#### Scenario: 客户端初始化
- **WHEN** PiBridgeClient 初始化
- **THEN** MUST 使用 vault 配置中的 `pi_bridge_url`（默认 `http://localhost:3100`）创建 httpx.AsyncClient

#### Scenario: 健康检查
- **WHEN** 调用 `PiBridgeClient.health_check()`
- **THEN** MUST 发送 `GET /health` 到 pi-bridge，返回 True/False

#### Scenario: 连接超时
- **WHEN** pi-bridge 请求超时（默认 300 秒）
- **THEN** MUST 抛出 `LLMTimeoutError`，日志记录请求详情（MUST NOT 记录 prompt 全文，仅记录 provider/model/prompt_id）

#### Scenario: pi-bridge 不可达
- **WHEN** pi-bridge 服务未运行或网络不可达
- **THEN** MUST 抛出 `LLMUnavailableError`，调用方（如 summarize）MUST 按其自身策略处理（记录错误、标记待重试等）

### Requirement: pi-bridge 进程生命周期管理
vault SHALL 在本地开发模式下自动管理 pi-bridge 进程。

#### Scenario: 自动启动
- **WHEN** vault 启动且 pi-bridge 健康检查失败（不可达）
- **THEN** MUST 作为子进程启动 `node pi-bridge/server.mjs`，等待健康检查通过后继续启动（超时 10 秒）

#### Scenario: 子进程环境变量继承
- **WHEN** vault 启动 pi-bridge 子进程
- **THEN** MUST 加载 vault 工作目录下的 `.env` 文件，将其中的环境变量（如 `LLM_API_KEY`、`LLM_API_BASE_URL`）注入子进程环境
- **THEN** `.env` 文件中的变量 MUST 与 `os.environ` 合并，`.env` 文件中的值覆盖已有环境变量

#### Scenario: 子进程日志输出
- **WHEN** vault 启动 pi-bridge 子进程
- **THEN** MUST 将子进程的 stdout 和 stderr 合并输出到日志文件 `{vault_data_path}/pi-bridge.log`（行缓冲模式）
- **THEN** 启动日志 MUST 记录日志文件路径

#### Scenario: Docker 模式跳过
- **WHEN** vault 启动且 pi-bridge 健康检查成功（已由 Docker Compose 启动）
- **THEN** MUST NOT 启动子进程，直接使用已运行的 pi-bridge

#### Scenario: 子进程崩溃重启
- **WHEN** pi-bridge 子进程意外退出
- **THEN** MUST 自动重启（最多 3 次，间隔 2 秒），超过重启上限后记录 ERROR 日志

#### Scenario: 优雅关闭
- **WHEN** vault 收到 shutdown 信号
- **THEN** MUST 向 pi-bridge 子进程发送 SIGTERM，等待最多 10 秒后 SIGKILL

### Requirement: 配置
vault SHALL 通过环境变量配置 pi-bridge 连接参数。

#### Scenario: pi-bridge URL 配置
- **WHEN** 环境变量 `HEMORY_VAULT_PI_BRIDGE_URL` 已设置
- **THEN** MUST 使用该 URL 连接 pi-bridge

#### Scenario: pi-bridge URL 默认值
- **WHEN** 环境变量 `HEMORY_VAULT_PI_BRIDGE_URL` 未设置
- **THEN** MUST 使用默认值 `http://localhost:3100`

#### Scenario: pi-bridge 禁用
- **WHEN** 环境变量 `HEMORY_VAULT_PI_BRIDGE_URL` 设置为空字符串
- **THEN** MUST 禁用 pi-bridge 集成，LLM 调用回退到 legacy 模式（直接 OpenAI SDK）
