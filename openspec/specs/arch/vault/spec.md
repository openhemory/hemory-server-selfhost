# spec.arch.vault

> Vault 技术架构约束：Python 3.11+, FastAPI, filesystem-first, SQLite index, Storage Backend 抽象

## Purpose

定义 vault 端点的技术栈、架构模式、代码组织、数据存储等技术约束，确保实现符合 "filesystem as source of truth" 和 "index as view" 的核心设计原则。

> **全局架构定位**: Vault 在全局 Local-First 架构中作为**服务端同步副本（Secondary Copy）**，不持有用户数据的主副本。用户数据的主副本（Primary Copy）存储在用户本地设备（iOS、Watch）上。Vault 的职责限于接收、存储和分发客户端同步过来的数据，用于跨平台同步和服务端处理（转写、声纹、摘要）。参见 `spec.arch.local-first-principles`。

## Requirements

### Requirement: 技术栈约束
Vault SHALL 使用以下技术栈：
- 语言：Python 3.11+
- Web 框架：FastAPI 0.104+
- ASGI 服务器：Uvicorn
- 数据验证：Pydantic 2.x
- 配置管理：pydantic-settings
- 数据库：SQLite 3.35+ (FTS5 支持)
- LLM 调用：OpenAI SDK (兼容 OpenRouter)
- 项目构建：hatchling

#### Scenario: Python 版本检查
- **WHEN** 编写新的 vault 代码
- **THEN** MUST 使用 Python 3.11+ 语法特性

#### Scenario: 异步优先
- **WHEN** 定义 API 端点或 I/O 操作
- **THEN** MUST 使用 async def，MUST NOT 使用同步函数（除非操作本身是同步的，如 SQLite）

#### Scenario: 项目结构
- **WHEN** 组织 vault 代码
- **THEN** MUST 使用 src layout：`src/hemory_vault/`

### Requirement: Filesystem-First 架构约束
Vault SHALL 遵循 "filesystem as source of truth" 原则：
- 所有用户数据 MUST 首先写入文件系统
- index.db MUST 视为可重建的查询加速层
- 文件系统损坏时，index.db 可丢弃重建
- index.db 损坏时，MUST 能从文件系统完全重建

> **注意：两层 "Source of Truth" 概念不矛盾**
> - **Vault 内部层面**: filesystem > index.db — index.db 是 filesystem 的查询加速视图，可从 filesystem 重建
> - **全局架构层面**: 用户本地设备 > Vault — Vault 的 filesystem 是服务端同步副本，用户设备上的数据才是主副本
>
> 两个层次各自独立：Vault 内部的 filesystem-first 确保 Vault 自身数据的可靠性；全局的 Local-First 确保用户数据主权。

#### Scenario: 数据写入顺序
- **WHEN** 摄入新会话数据
- **THEN** MUST 先写入文件系统（SRT、meta.json、speakers.json），再更新 index.db

#### Scenario: 数据恢复
- **WHEN** index.db 损坏或丢失
- **THEN** MUST 能通过 `rebuild-index` 命令从文件系统完全重建

#### Scenario: 数据一致性
- **WHEN** 文件写入失败
- **THEN** MUST 回滚 index.db 事务，确保文件系统和索引一致

### Requirement: Storage Backend 抽象约束
Vault SHALL 通过 Storage Backend 抽象层隔离存储实现：
- 所有文件 I/O MUST 通过 StorageBackend 接口
- 第一阶段 MUST 实现 LocalStorageBackend
- 未来扩展 S3Backend MUST NOT 修改上层业务逻辑
- index.db MUST NOT 通过 Storage Backend（SQLite 不支持对象存储）

#### Scenario: 文件操作抽象
- **WHEN** 需要读写用户数据文件
- **THEN** MUST 调用 StorageBackend 接口（read、write、exists、list、delete），MUST NOT 直接使用 pathlib 或 open()

#### Scenario: 路径安全
- **WHEN** LocalStorageBackend 解析路径
- **THEN** MUST 检测路径遍历攻击（`../`），拒绝越界访问

#### Scenario: 后端可替换
- **WHEN** 未来需要支持 S3 存储
- **THEN** 只需实现 S3StorageBackend，MUST NOT 修改 core、api 层代码

### Requirement: SQLite 索引约束
Vault SHALL 使用 SQLite 作为查询索引：
- 每个用户 MUST 有独立的 index.db
- MUST 启用 WAL 模式支持并发读写
- MUST 使用 FTS5 扩展提供全文搜索
- Schema 版本 MUST 记录在 schema_version 表

#### Scenario: WAL 模式
- **WHEN** 打开 index.db 连接
- **THEN** MUST 执行 `PRAGMA journal_mode=WAL`

#### Scenario: FTS5 配置
- **WHEN** 创建 utterances_fts 虚拟表
- **THEN** MUST 使用 `tokenize='unicode61'` 支持中文分词

#### Scenario: Schema 版本管理
- **WHEN** vault 升级导致 schema 变更
- **THEN** MUST 检查 schema_version，版本不匹配时提示重建索引

#### Scenario: 索引同步
- **WHEN** 文件系统数据变更
- **THEN** MUST 通过 FTS5 触发器自动同步 utterances_fts

### Requirement: DDD 子域划分约束
Vault SHALL 按 DDD 子域组织代码：
```
src/hemory_vault/
├── config.py                    # 全局配置
├── cli.py                       # CLI 入口
├── shared/                      # 共享基础设施
│   ├── storage/                 # Storage Backend 抽象
│   │   ├── backend.py           # 抽象接口
│   │   ├── local.py             # LocalStorageBackend
│   │   └── index.py             # SQLite index.db 管理
│   └── models.py                # 共享数据模型
├── ingest/                      # 数据摄入子域
│   ├── api.py                   # POST /ingest/* 端点
│   ├── models.py                # 请求/响应模型
│   ├── services.py              # 摄入编排服务
│   └── chain.py                 # 后处理链
├── core_data/                   # 核心数据子域
│   ├── api.py                   # 查询端点（未来）
│   ├── models.py                # Conversation/Utterance/Speaker 模型
│   ├── services.py              # 查询服务
│   ├── srt_parser.py            # SRT 解析
│   ├── filesystem.py            # 文件系统操作
│   ├── search.py                # 全文搜索
│   └── retention.py             # 数据保留
├── voiceprint/                  # 声纹子域
│   ├── api.py                   # 声纹管理端点（未来）
│   ├── models.py                # Voiceprint 模型
│   └── services.py              # 声纹匹配服务
└── summarize/                   # 摘要子域
    ├── api.py                   # 摘要管理端点（未来）
    ├── models.py                # Summary 模型
    └── services.py              # LLM 调用服务
```

#### Scenario: 子域职责
- **WHEN** 新增功能
- **THEN** MUST 先确定归属子域：
  - **shared**: Storage Backend、index.db、共享模型
  - **ingest**: 接收 Worker 数据、触发后处理链、健康检查
  - **core_data**: Conversation/Utterance/Speaker 查询、搜索、保留
  - **voiceprint**: 声纹注册、匹配、命名
  - **summarize**: LLM 摘要生成、上下文生成

#### Scenario: 子域依赖
- **WHEN** 编写代码
- **THEN** MUST 遵循依赖方向：`ingest → core_data/voiceprint/summarize → shared`，MUST NOT 反向依赖

#### Scenario: 子域独立性
- **WHEN** 某个子域需要修改
- **THEN** MUST 只修改该子域内的代码，MUST NOT 影响其他子域（除非接口变更）

#### Scenario: 跨端协作
- **WHEN** 需要与 router/worker 协作调试
- **THEN** 子域边界清晰，便于定位问题（如 ingest 子域对应 worker 输出，voiceprint 子域对应 worker 声纹处理）

### Requirement: 配置管理约束
Vault SHALL 使用 pydantic-settings 管理配置：
- 配置 MUST 通过环境变量或 .env 文件加载
- 环境变量前缀 MUST 为 `HEMORY_VAULT_`
- 配置类 MUST 继承 BaseSettings
- 敏感配置（API Key）MUST 标记为 Optional，运行时检查

#### Scenario: 配置加载
- **WHEN** vault 启动
- **THEN** MUST 从环境变量加载配置，未设置时使用默认值

#### Scenario: 配置验证
- **WHEN** 配置项缺失或格式错误
- **THEN** MUST 在启动时抛出 ValidationError，MUST NOT 运行时才报错

#### Scenario: 敏感配置
- **WHEN** 配置包含 API Key 或密钥
- **THEN** MUST 从环境变量读取，MUST NOT 硬编码或提交到版本控制

### Requirement: 多用户隔离约束
Vault SHALL 严格隔离用户数据：
- 用户目录 MUST 使用 hash 编码的 user_id
- 路径 MUST 包含 user_id：`{vault_data_path}/{user_id}/`
- 跨用户访问 MUST 被拒绝
- user_id MUST NOT 包含用户真实身份信息

#### Scenario: 用户目录命名
- **WHEN** 创建用户目录
- **THEN** user_id MUST 为 hash 值（如 SHA-256 前 16 位），MUST NOT 使用邮箱或姓名

#### Scenario: 路径校验
- **WHEN** 访问用户数据
- **THEN** MUST 验证路径包含正确的 user_id，MUST NOT 允许跨用户访问

### Requirement: 后处理链约束
Vault SHALL 使用异步后处理链：
- 后处理链 MUST 在摄入接口返回后异步执行
- 步骤顺序 MUST 为：声纹匹配 → 摘要生成 → 上下文生成
- 步骤失败 MUST 独立处理，MUST NOT 阻塞后续步骤
- 状态 MUST 可查询：pending/processing/completed/failed/skipped

#### Scenario: 异步执行
- **WHEN** 转写数据摄入完成
- **THEN** MUST 使用 BackgroundTasks 异步触发后处理链，立即返回 201

#### Scenario: 步骤独立性
- **WHEN** 声纹匹配失败
- **THEN** MUST 标记为 failed，继续执行摘要生成（使用 spk_NN 标签）

#### Scenario: 状态持久化
- **WHEN** 后处理链执行中
- **THEN** MUST 在内存中维护状态，支持 `/ingest/status/{conv_id}` 查询

### Requirement: LLM 集成约束
Vault SHALL 支持可配置的 LLM 提供商：
- MUST 支持 OpenRouter（默认）
- MUST 支持自定义 OpenAI 兼容端点
- MUST 支持禁用摘要生成
- LLM 调用失败 MUST NOT 影响其他功能

#### Scenario: OpenRouter 配置
- **WHEN** 配置 `llm_provider: openrouter`
- **THEN** MUST 使用 `https://openrouter.ai/api/v1` 作为 base_url

#### Scenario: 自定义端点
- **WHEN** 配置 `llm_provider: custom` 和 `llm_base_url`
- **THEN** MUST 使用指定的 base_url 和 llm_model

#### Scenario: LLM 失败处理
- **WHEN** LLM API 调用失败
- **THEN** MUST 记录错误日志，标记摘要为待生成，MUST NOT 影响数据摄入和索引

### Requirement: 认证约束
Vault 摄入接口 SHALL 使用共享密钥认证：
- 认证 MUST 通过 `X-Ingest-Secret` header
- 密钥 MUST 从配置读取（`ingest_secret`）
- 密钥为 None 时 MUST 禁用认证（私有部署模式）
- 认证失败 MUST 返回 401

#### Scenario: 认证检查
- **WHEN** 请求摄入接口
- **THEN** MUST 验证 `X-Ingest-Secret` header 与配置的 `ingest_secret` 匹配

#### Scenario: 私有部署
- **WHEN** `ingest_secret` 未配置
- **THEN** MUST 跳过认证检查，允许所有请求

### Requirement: 错误处理约束
Vault SHALL 遵循统一的错误处理：
- 业务错误 MUST 使用 HTTPException
- 文件系统错误 MUST 清理部分写入的文件
- index.db 错误 MUST 回滚事务
- 500 错误 MUST NOT 暴露内部路径或堆栈

#### Scenario: 原子性保证
- **WHEN** 摄入过程中发生错误
- **THEN** MUST 清理已写入的文件，回滚 index.db 事务，返回 500

#### Scenario: 错误响应
- **WHEN** 返回错误
- **THEN** MUST 使用 Pydantic 模型定义响应格式，包含 detail 字段

### Requirement: 测试约束
Vault SHALL 遵循测试规范：
- 单元测试 MUST 使用 pytest
- 测试 MUST 使用 tmp_path fixture 隔离文件系统
- 测试 MUST 使用内存 SQLite（`:memory:`）或临时文件
- 测试覆盖率 SHOULD 达到 80%+

#### Scenario: 测试隔离
- **WHEN** 运行测试
- **THEN** MUST 使用 tmp_path 创建临时目录，MUST NOT 污染真实数据目录

#### Scenario: 异步测试
- **WHEN** 测试异步函数
- **THEN** MUST 使用 pytest-asyncio，标记为 `@pytest.mark.asyncio`

### Requirement: CLI 约束
Vault SHALL 提供 CLI 命令：
- 入口命令：`hemory-vault`
- 子命令：`serve`（启动服务）、`rebuild-index`（重建索引）
- 参数 MUST 使用 argparse 解析
- 帮助信息 MUST 清晰描述用途和参数

#### Scenario: CLI 入口
- **WHEN** 安装 vault 包
- **THEN** MUST 注册 `hemory-vault` 命令到 PATH

#### Scenario: 子命令设计
- **WHEN** 执行 `hemory-vault serve`
- **THEN** MUST 启动 uvicorn 服务器，支持 --host、--port、--reload 参数

### Requirement: Agent 检查清单
Agent 在实现 vault 代码前 SHALL 检查：
- [ ] 使用 Python 3.11+ 语法
- [ ] 使用 src layout 项目结构
- [ ] 文件 I/O 通过 StorageBackend 接口
- [ ] 先写文件系统，再更新 index.db
- [ ] SQLite 启用 WAL 模式
- [ ] FTS5 使用 unicode61 tokenizer
- [ ] 配置通过 pydantic-settings 管理
- [ ] 后处理链使用 BackgroundTasks
- [ ] LLM 调用失败不影响其他功能
- [ ] 测试使用 tmp_path 隔离

#### Scenario: 代码审查
- **WHEN** Agent 完成 vault 代码实现
- **THEN** MUST 逐项检查清单，确保全部通过
