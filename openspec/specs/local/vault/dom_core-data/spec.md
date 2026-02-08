# spec.local.vault.dom_core-data

> 用户核心数据领域模型，基于 v3.0 信息架构管理会话、Utterance、说话人、摘要、上下文等数据

## Purpose

管理 vault 的核心数据实体（Conversation、Utterance、Speaker）及其查询、搜索、上下文合并、数据保留等业务逻辑。

## Requirements

### Requirement: Conversation（会话）管理
Core Data SHALL 以 Conversation 为核心实体，每个 Conversation 对应一个会话目录。

#### Scenario: 会话 ID 格式
- **WHEN** 创建新会话
- **THEN** 会话 ID MUST 遵循 `conv_YYYYMMDD_HHmmss[_NN]` 格式，从录音时间生成

#### Scenario: 查询会话列表
- **WHEN** 请求会话列表（可选参数：时间范围、说话人、关键词、分页）
- **THEN** MUST 从 index.db 查询，按 recorded_at 降序返回

#### Scenario: 查询单个会话
- **WHEN** 请求指定 conv_id 的会话详情
- **THEN** MUST 返回 meta.json 元信息、speakers.json 说话人映射、summary.md 摘要（如有）、后处理链状态

#### Scenario: 会话路径解析
- **WHEN** 给定 conv_id `conv_20251203_140000`
- **THEN** MUST 解析月份目录为 `conversations/202512/conv_20251203_140000/`

### Requirement: Utterance（发言）管理
Core Data SHALL 以 SRT 序号作为 Utterance 的唯一标识，遵循 v3.0 "序号即锚点" 原则。

#### Scenario: Utterance 解析
- **WHEN** 读取会话的 conv.srt
- **THEN** MUST 解析每个 SRT 条目为 Utterance，提取：id（序号）、start_ms、end_ms、speaker_label（从 `[spk_NN]` 提取）、text

#### Scenario: URI 定位
- **WHEN** 使用 URI `conv_20251203_140000#42` 定位 Utterance
- **THEN** MUST 解析为会话 `conv_20251203_140000` 的第 42 条 Utterance

#### Scenario: 按会话查询 Utterances
- **WHEN** 请求指定 conv_id 的所有 Utterances
- **THEN** MUST 返回该会话所有 Utterance，按序号升序排列

#### Scenario: 按说话人查询 Utterances
- **WHEN** 请求指定说话人（姓名或 voiceprint_id）的所有 Utterances
- **THEN** MUST 通过 index.db 查询该说话人在所有会话中的发言

#### Scenario: 按时间范围查询 Utterances
- **WHEN** 请求指定会话内 start_ms 到 end_ms 范围的 Utterances
- **THEN** MUST 返回时间范围内的所有 Utterance

### Requirement: Speaker（说话人）管理
Core Data SHALL 管理说话人信息，整合 speakers.json（会话级）和 voiceprints/registry.json（全局级）。

#### Scenario: 说话人标签格式
- **WHEN** SRT 中包含说话人标记
- **THEN** MUST 识别 `[spk_NN]` 格式标签

#### Scenario: 说话人姓名解析
- **WHEN** 查询 Utterance 的说话人姓名
- **THEN** MUST 从对应会话的 speakers.json 查找 spk_NN → name 映射；name 为 null 时返回原始标签

#### Scenario: 全局说话人索引
- **WHEN** 请求所有已识别的说话人列表
- **THEN** MUST 从 index.db speakers 表查询，返回 voiceprint_id、name、出现会话数、最近出现时间

#### Scenario: 说话人跨会话关联
- **WHEN** 同一 voiceprint_id 出现在多个会话中
- **THEN** MUST 能通过 voiceprint_id 关联该说话人在所有会话中的发言

#### Scenario: 说话人详情
- **WHEN** 请求指定 voiceprint_id 的说话人详情
- **THEN** MUST 返回姓名、注册时间、参与的所有会话列表（含每个会话的发言数量）

### Requirement: Summary（摘要）管理
Core Data SHALL 通过 summary.md 文件管理会话摘要。

#### Scenario: 读取摘要
- **WHEN** 请求指定 conv_id 的摘要
- **THEN** MUST 读取 `conv_xxx/summary.md` 文件内容；文件不存在时返回空

#### Scenario: 摘要可重建
- **WHEN** summary.md 丢失
- **THEN** 系统 MUST 标记该会话摘要为缺失，可通过重新生成恢复

### Requirement: Context（上下文）管理
Core Data SHALL 管理两级 hemory.md 上下文。

#### Scenario: 读取全局上下文
- **WHEN** 请求全局用户上下文
- **THEN** MUST 读取 vault 根目录的 hemory.md 文件内容

#### Scenario: 读取会话上下文
- **WHEN** 请求指定 conv_id 的会话上下文
- **THEN** MUST 读取 `conv_xxx/hemory.md` 文件内容；文件不存在时返回空

#### Scenario: 合并上下文
- **WHEN** AI 工具需要完整上下文
- **THEN** MUST 合并全局 hemory.md 和会话 hemory.md，会话级优先于全局级

### Requirement: 全文搜索
Core Data SHALL 通过 index.db FTS5 索引提供跨会话全文搜索能力。

#### Scenario: 关键词搜索
- **WHEN** 使用关键词搜索转写内容
- **THEN** MUST 通过 FTS5 索引返回匹配的 Utterance 列表，每条包含 conv_id、序号、说话人姓名、时间戳、匹配文本

#### Scenario: 搜索结果带上下文
- **WHEN** 搜索返回匹配的 Utterance
- **THEN** MUST 支持返回匹配 Utterance 前后各 N 条作为上下文窗口

#### Scenario: 多条件组合搜索
- **WHEN** 搜索条件包含关键词 + 时间范围 + 说话人
- **THEN** MUST 支持条件组合过滤

#### Scenario: 搜索结果分页
- **WHEN** 搜索结果超过 20 条
- **THEN** MUST 默认返回前 20 条，支持 `limit` 和 `offset` 参数

### Requirement: 数据保留策略
Core Data SHALL 支持可配置的数据保留策略。

#### Scenario: 默认保留策略
- **WHEN** 未配置数据保留策略
- **THEN** MUST 保留所有数据，不自动清理

#### Scenario: 按时间保留
- **WHEN** 配置了 `retention_days: N`
- **THEN** MUST 清理超过 N 天的会话目录及其 index.db 中的索引记录

#### Scenario: 声纹档案和全局文件不受保留策略影响
- **WHEN** 执行数据清理
- **THEN** 全局 hemory.md、voiceprints/ 目录和 speakers 全局索引 MUST NOT 被清理
