## 1. 项目结构与基础设施

- [x] 1.1 创建 `vault/` 顶层目录，初始化 Python 项目结构（pyproject.toml、src/hemory_vault/）
- [x] 1.2 添加 Python 依赖：`uvicorn`、`fastapi`、`openai`（LLM 调用）
- [x] 1.3 创建配置模块，支持 `vault_data_path`、`storage_backend`、`port`、`ingest_secret`、`voiceprint_enabled`、`voiceprint_threshold`、`summarize_enabled`、`llm_provider`、`llm_api_key`、`llm_model` 等
- [x] 1.4 创建 `hemory-vault` CLI 入口命令（子命令：serve、rebuild-index）

## 2. 文件系统存储层（inf_storage）

- [x] 2.1 实现 Storage Backend 抽象层接口（read、write、exists、list、delete）
- [x] 2.2 实现 LocalStorageBackend（本地文件系统后端，第一阶段默认）
- [x] 2.3 实现多用户目录隔离：`{vault_data_path}/{user_id}/` 结构，user_id 为 hash 唯一编码
- [x] 2.4 实现用户数据空间初始化：创建 `hemory.md` 模板、`conversations/`、`voiceprints/`（含空 registry.json）、`index.db`
- [x] 2.5 实现用户空间完整性校验（启动时检查，缺失目录自动补建）
- [x] 2.6 实现会话目录创建：`{user_id}/conversations/YYYYMM/conv_YYYYMMDD_HHmmss/`
- [x] 2.7 实现 conv.srt 文件写入（保持 `[spk_NN]` 原始标签）
- [x] 2.8 实现 meta.json 文件写入和更新
- [x] 2.9 实现 speakers.json 生成（从 SRT 解析 spk_NN）和更新（声纹匹配后填充 name/voiceprint_id）
- [x] 2.10 实现 summary.md、hemory.md（会话级）文件写入
- [x] 2.11 实现 agents/ 目录管理和 Agent 结果文件写入（自动递增 sequence）
- [x] 2.12 实现声纹档案目录：`{user_id}/voiceprints/` + `registry.json` 管理（向量存储方案独立规划）

## 3. index.db 索引层（inf_storage，每用户独立）

- [x] 3.1 实现 index.db 创建（每用户独立）：conversations 表、utterances 表、speakers 表、schema_version 表
- [x] 3.2 启用 WAL 模式，支持并发读写
- [x] 3.3 创建 utterances_fts（FTS5）虚拟表，索引 Utterance text 字段（支持中文）
- [x] 3.4 实现索引更新：会话摄入时同步写入 conversations + utterances + FTS5
- [x] 3.5 实现 speakers 全局索引更新（声纹匹配后）
- [x] 3.6 实现 `rebuild-index` 命令：支持 `--user {user_id}` 单用户重建、`--all` 全部重建、`--incremental` 增量更新
- [x] 3.7 实现 schema 版本管理（版本检查 + 迁移/重建）

## 4. 核心数据层（dom_core-data）

- [x] 4.1 实现 Conversation 查询：列表（分页/时间范围/说话人过滤）、详情（聚合 meta+speakers+summary+状态）
- [x] 4.2 实现 Utterance 查询：按会话、按说话人、按时间范围、URI 定位（conv_id#序号）
- [x] 4.3 实现 SRT 解析器：解析 Utterance（id、start_ms、end_ms、speaker_label、text）
- [x] 4.4 实现 Speaker 查询：全局列表、详情（含关联会话）、跨会话关联（通过 voiceprint_id）
- [x] 4.5 实现全文搜索：关键词 + 时间范围 + 说话人组合过滤，带上下文窗口，分页
- [x] 4.6 实现上下文合并：全局 hemory.md + 会话 hemory.md，会话级优先
- [x] 4.7 实现数据保留策略（可配置 retention_days，声纹档案和全局文件豁免）

## 5. 声纹管理（dom_voiceprint）

- [x] 5.1 实现声纹档案库管理：voiceprints/ 目录初始化、registry.json 读写
- [x] 5.2 实现声纹注册：生成 voiceprint_id（vp_NNN）、持久化声纹向量、更新 registry.json
- [x] 5.3 实现声纹匹配：提取音频片段 → 计算向量 → 与已有声纹比对 → 更新 speakers.json
- [x] 5.4 实现声纹命名：更新 registry.json 和 index.db speakers 表
- [x] 5.5 实现声纹推理模型预加载（GPU 优先）和模型不可用时的降级处理
- [x] 5.6 实现声纹匹配配置（阈值、启用/禁用）

## 6. 摘要生成（dom_summarize）

- [x] 6.1 实现摘要生成：读取 conv.srt（姓名替换）+ hemory.md → 调用 LLM → 写入 summary.md
- [x] 6.2 实现上下文生成：生成会话级 hemory.md（说话人识别结果、主题、术语）
- [x] 6.3 实现 LLM 调用配置（OpenRouter / 自定义端点 / 禁用）
- [x] 6.4 实现 LLM 调用失败的错误处理和重试
- [x] 6.5 实现摘要重新生成（手动触发、声纹更新后批量重新生成）

## 7. 数据摄入 API（app_ingest）

- [x] 7.1 实现 `POST /ingest/transcription`：携带 user_id，定位用户目录、创建会话目录、写入文件、更新索引、触发后处理链
- [x] 7.2 实现后处理链编排：声纹匹配 → 摘要生成 → 上下文生成（异步、顺序、步骤独立）
- [x] 7.3 实现 `GET /ingest/status/{conv_id}`：查询后处理链各步骤状态
- [x] 7.4 实现 `POST /ingest/retry/{conv_id}/{step}`：重试指定后处理步骤
- [x] 7.5 实现 `POST /ingest/agent-result`：写入 agents/ 目录
- [x] 7.6 实现幂等处理逻辑（重复 conv_id 检测）
- [x] 7.7 实现写入原子性（失败时清理部分文件 + 回滚索引事务）
- [x] 7.8 实现摄入接口认证（共享密钥 `ingest_secret`）
- [x] 7.9 实现 `GET /health` 健康检查端点（含声纹模型状态）

## 8. 测试与文档

- [x] 8.1 Storage Backend 抽象层 + LocalStorageBackend 单元测试
- [x] 8.2 文件系统存储层单元测试（目录创建、SRT 写入、speakers.json、meta.json、voiceprints/）
- [x] 8.3 index.db 索引层单元测试（创建、WAL、FTS5、rebuild-index）
- [x] 8.4 SRT 解析器单元测试（标准格式、说话人标签提取、时间戳转换、边界情况）
- [x] 8.5 核心数据层单元测试（查询、全文搜索、上下文合并、数据保留）
- [x] 8.6 声纹管理单元测试（注册、匹配、命名、registry.json 读写）
- [x] 8.7 摘要生成单元测试（LLM 调用 mock、摘要写入、上下文生成）
- [x] 8.8 摄入 API 集成测试（各端点、后处理链、幂等、原子性、认证）
- [x] 8.9 编写 vault README：架构、文件系统结构、安装、配置、端点职责说明
