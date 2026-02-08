# spec.local.vault.inf_storage

> vault 存储基础设施：Storage Backend 抽象层 + 多用户隔离 + 功能域目录 + index.db（SQLite）查询索引
>
> 第一阶段只实现本地文件系统后端（LocalStorageBackend），S3 等对象存储后端在独立 change 中规划。

## Purpose

提供 vault 的存储基础设施，包括 Storage Backend 抽象层、多用户目录隔离、文件系统结构管理、SQLite index.db 索引和 FTS5 全文搜索。

## Requirements

### Requirement: Storage Backend 抽象层
vault SHALL 通过 Storage Backend 抽象层进行所有文件读写操作，使底层存储可替换。

#### Scenario: 抽象接口
- **WHEN** vault 的任何模块需要读写用户数据文件
- **THEN** MUST 通过 Storage Backend 接口操作（read、write、exists、list、delete），MUST NOT 直接调用文件系统 API

#### Scenario: 本地文件系统后端（第一阶段）
- **WHEN** 配置 `storage_backend: local`（默认值）
- **THEN** MUST 使用 LocalStorageBackend，将路径映射到本地文件系统

#### Scenario: 后端可替换
- **WHEN** 未来需要支持 S3 等对象存储
- **THEN** 只需实现新的 StorageBackend，MUST NOT 修改上层业务逻辑

#### Scenario: index.db 不经过 Storage Backend
- **WHEN** 读写 index.db
- **THEN** MUST 直接使用本地文件系统（SQLite 不支持对象存储），index.db 始终存储在本地

### Requirement: 多用户目录隔离
vault SHALL 在根目录下按 user_id（hash 唯一编码）隔离用户数据，每个用户拥有独立的数据空间。

#### Scenario: 用户目录创建
- **WHEN** vault 首次收到某 user_id 的请求且该用户目录不存在
- **THEN** MUST 创建 `{vault_data_path}/{user_id}/` 目录及其标准子结构

#### Scenario: user_id 格式
- **WHEN** 创建用户目录
- **THEN** user_id MUST 为 hash 唯一编码（如 SHA-256 前 16 位十六进制），MUST NOT 包含用户真实身份信息

#### Scenario: 用户数据隔离
- **WHEN** 处理某 user_id 的请求
- **THEN** MUST 只访问该 user_id 目录下的数据，MUST NOT 跨用户访问

#### Scenario: 数据路径配置
- **WHEN** 配置文件中指定了 `vault_data_path`
- **THEN** MUST 使用指定路径作为 vault 根目录；未指定时 MUST 使用默认路径 `~/.hemory/vault/`

### Requirement: 用户数据空间初始化
vault SHALL 为每个用户创建标准的功能域目录结构。

#### Scenario: 用户空间初始化
- **WHEN** 首次为某 user_id 创建数据空间
- **THEN** MUST 创建以下结构：
  - `{user_id}/hemory.md`（全局用户上下文，空模板）
  - `{user_id}/index.db`（SQLite 索引）
  - `{user_id}/conversations/`（会话转写功能域）
  - `{user_id}/voiceprints/`（声纹档案功能域，含空 `registry.json`）

#### Scenario: 用户空间已存在
- **WHEN** 用户目录已存在
- **THEN** MUST 校验目录结构完整性，缺失的功能域目录 MUST 自动补建

#### Scenario: 预留功能域目录
- **WHEN** 未来需要新增功能域（如 notes/、documents/）
- **THEN** 只需在用户目录下创建新子目录，MUST NOT 影响已有功能域数据

### Requirement: 会话目录管理
vault SHALL 在 `conversations/` 功能域下为每个会话创建独立目录。

#### Scenario: 创建会话目录
- **WHEN** 收到新会话的数据摄入请求
- **THEN** MUST 创建 `{user_id}/conversations/YYYYMM/conv_YYYYMMDD_HHmmss/` 目录

#### Scenario: 同一秒多个会话
- **WHEN** 同一秒内有多个会话
- **THEN** MUST 使用 `_NN` 后缀区分：`conv_YYYYMMDD_HHmmss_01`、`conv_YYYYMMDD_HHmmss_02`

#### Scenario: 会话目录文件写入
- **WHEN** 会话数据摄入完成
- **THEN** 会话目录 MUST 包含：`conv.srt`（主数据）、`meta.json`（元信息）、`speakers.json`（说话人映射）

### Requirement: SRT 文件作为主数据
vault SHALL 将 conv.srt 视为唯一数据源（Single Source of Truth），其他文件均为索引或视图。

#### Scenario: SRT 文件写入
- **WHEN** 收到转写数据
- **THEN** MUST 将 SRT 内容写入 `conv_xxx/conv.srt`，保持标准 SRT 格式，说话人使用 `[spk_NN]` 原始标签

#### Scenario: SRT 文件不可自动修改
- **WHEN** 声纹匹配完成后识别出说话人姓名
- **THEN** MUST NOT 修改 conv.srt 中的 `[spk_NN]` 标签，姓名映射 MUST 写入 speakers.json

#### Scenario: SRT 文件人类可读
- **WHEN** 用户用任何文本编辑器打开 conv.srt
- **THEN** 文件 MUST 是标准 SRT 格式，可直接阅读

### Requirement: meta.json 元信息文件
vault SHALL 为每个会话维护 meta.json 文件。

#### Scenario: meta.json 写入
- **WHEN** 会话数据摄入完成
- **THEN** MUST 写入 meta.json，包含 version、id、created_at、audio（file/duration_ms）、srt（file/utterance_count/language）

#### Scenario: meta.json 更新
- **WHEN** 会话的附加信息（如 schedule、topics）可用时
- **THEN** MUST 合并更新 meta.json，MUST NOT 覆盖已有字段

### Requirement: speakers.json 说话人映射文件
vault SHALL 为每个会话维护 speakers.json。

#### Scenario: speakers.json 初始生成
- **WHEN** 转写数据摄入完成
- **THEN** MUST 从 SRT 解析所有 `[spk_NN]` 标签，生成 speakers.json，初始 name 和 voiceprint_id 为 null

#### Scenario: 声纹匹配后更新
- **WHEN** 声纹识别完成
- **THEN** MUST 更新 speakers.json 中对应 spk_NN 的 name 和 voiceprint_id 字段

#### Scenario: speakers.json 可重建
- **WHEN** speakers.json 丢失
- **THEN** MUST 能从 conv.srt 重新解析生成（name 和 voiceprint_id 需要重新匹配）

### Requirement: summary.md 摘要文件
vault SHALL 以 Markdown 文件存储会话摘要。

#### Scenario: 摘要写入
- **WHEN** 摘要生成完成
- **THEN** MUST 写入 `conv_xxx/summary.md`

#### Scenario: 摘要覆盖
- **WHEN** 同一会话重新生成摘要
- **THEN** MUST 覆盖已有 summary.md

### Requirement: hemory.md 上下文文件
vault SHALL 支持两级上下文文件：全局级和会话级。

#### Scenario: 全局 hemory.md
- **WHEN** 用户空间初始化
- **THEN** MUST 在 `{user_id}/` 下创建 hemory.md 模板（用户可手工编辑）

#### Scenario: 会话级 hemory.md
- **WHEN** 会话的上下文数据可用时
- **THEN** MUST 写入 `conv_xxx/hemory.md`

#### Scenario: 上下文优先级
- **WHEN** 查询需要合并上下文
- **THEN** 会话级 hemory.md MUST 优先于全局 hemory.md

### Requirement: agents/ 目录管理
vault SHALL 为 Agent 生成结果提供 agents/ 子目录。

#### Scenario: Agent 结果写入
- **WHEN** 收到 Agent 生成的结果文件
- **THEN** MUST 写入 `conv_xxx/agents/{agent_name}_{sequence}.{ext}`

#### Scenario: 多版本保留
- **WHEN** 同一 Agent 重新生成结果
- **THEN** MUST 递增 sequence（001 → 002 → 003），保留历史版本

### Requirement: 声纹档案目录
vault SHALL 在 `voiceprints/` 功能域下预留声纹档案空间。

#### Scenario: 声纹目录初始化
- **WHEN** 用户空间初始化
- **THEN** MUST 创建 `{user_id}/voiceprints/` 目录和空的 `registry.json`

#### Scenario: 声纹注册表
- **WHEN** 声纹注册或更新
- **THEN** MUST 更新 `{user_id}/voiceprints/registry.json`（voiceprint_id、name、created_at）

> **注意**：声纹向量的底层存储方案（向量数据库选型等）将在独立 change 中规划。

### Requirement: index.db 索引数据库（每用户独立）
vault SHALL 为每个用户维护独立的 index.db，该索引可从文件系统完全重建。

#### Scenario: index.db 创建
- **WHEN** 用户空间首次初始化
- **THEN** MUST 在 `{user_id}/` 下创建 index.db，建立 conversations、utterances、utterances_fts（FTS5）、speakers 表

#### Scenario: index.db WAL 模式
- **WHEN** 打开 index.db 连接
- **THEN** MUST 启用 WAL 模式，允许读取和数据摄入写入并发

#### Scenario: index.db 丢失重建
- **WHEN** 某用户的 index.db 文件丢失或损坏
- **THEN** vault MUST 能通过扫描该用户的文件系统完全重建 index.db

#### Scenario: index.db schema 版本管理
- **WHEN** vault 升级后 index.db schema 变更
- **THEN** MUST 支持版本迁移或直接重建

### Requirement: FTS5 全文搜索索引
vault SHALL 使用 SQLite FTS5 扩展为转写文本提供全文搜索能力。

#### Scenario: FTS5 索引创建
- **WHEN** index.db 初始化
- **THEN** MUST 创建 utterances_fts 虚拟表，索引 Utterance 的 text 字段

#### Scenario: FTS5 索引更新
- **WHEN** 新的会话数据摄入完成
- **THEN** MUST 同步更新 FTS5 索引

#### Scenario: 中文搜索
- **WHEN** 使用中文关键词搜索
- **THEN** MUST 能正确匹配中文转写内容

### Requirement: 索引重建命令
vault SHALL 提供 `rebuild-index` 命令，从文件系统重建 index.db。

#### Scenario: 单用户重建
- **WHEN** 执行 `hemory-vault rebuild-index --user {user_id}`
- **THEN** MUST 删除该用户的 index.db，扫描其文件系统重建完整索引

#### Scenario: 全部用户重建
- **WHEN** 执行 `hemory-vault rebuild-index --all`
- **THEN** MUST 遍历所有用户目录，逐一重建 index.db

#### Scenario: 增量更新
- **WHEN** 执行 `hemory-vault rebuild-index --user {user_id} --incremental`
- **THEN** MUST 只索引 index.db 中不存在的新会话目录

#### Scenario: 重建进度
- **WHEN** 重建过程中
- **THEN** MUST 输出进度信息（已处理/总数）
