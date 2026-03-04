# spec.local.vault.app_timeline-query

> Vault 提供时间线查询 API（按日期、按日期范围）

## Dependencies

- `spec.domain.sync.timeline-data-model`
- `spec.local.vault.inf_storage`

## ADDED Requirements

### Requirement: 按日期查询时间线
Vault SHALL 提供 API 查询指定日期的时间线数据。

#### Scenario: 查询某日时间线
- **WHEN** GET `/timeline/{date}`（date 格式 YYYY-MM-DD），已认证用户
- **THEN** MUST 读取 `{user_id}/timeline/{YYYY}/{MMDD}.json` 并返回完整内容
- **THEN** 响应 MUST 包含 `date`、`version`、`updated_at`、`segments` 字段
- **THEN** 响应 MAY 包含 `srt_generated_at` 字段（全日 SRT 最后生成时间，ISO 8601）
- **THEN** 响应 MAY 包含 `density_generated_at` 字段（说话密度最后生成时间，ISO 8601）

#### Scenario: 条件请求（版本比较）
- **WHEN** GET `/timeline/{date}` 携带 `If-None-Match: {version}` 请求头
- **THEN** 若服务端 version 与请求一致，MUST 返回 304 Not Modified
- **THEN** 若 version 不一致，MUST 返回 200 和完整数据

#### Scenario: 查询无数据的日期
- **WHEN** 指定日期没有时间线文件
- **THEN** MUST 返回 200，body 为 `{"date": "YYYY-MM-DD", "version": 0, "updated_at": null, "segments": []}`

#### Scenario: 日期格式校验
- **WHEN** date 参数格式不合法
- **THEN** MUST 返回 422

### Requirement: 按日期范围查询时间线
Vault SHALL 提供 API 查询日期范围内的时间线摘要。

#### Scenario: 查询日期范围
- **WHEN** GET `/timeline/range?start={date}&end={date}`，已认证用户
- **THEN** MUST 返回范围内每天的时间线摘要（不含完整 segments 详情）
- **THEN** 每天的摘要 MUST 包含：`date`、`version`、`segment_count`（该日录音会话数）、`total_duration_ms`（该日总录音时长）

#### Scenario: 范围内无数据的日期
- **WHEN** 范围内某些日期没有时间线文件
- **THEN** 这些日期 MUST NOT 出现在返回结果中（只返回有数据的日期）

#### Scenario: 范围校验
- **WHEN** start > end 或范围超过 365 天
- **THEN** MUST 返回 422

#### Scenario: 默认范围
- **WHEN** 未提供 start 和 end 参数
- **THEN** MUST 默认返回最近 30 天的时间线摘要

### Requirement: 时间线查询认证
时间线查询 API SHALL 仅返回已认证用户自己的数据。

#### Scenario: JWT 认证用户
- **WHEN** JWT 认证的用户请求时间线
- **THEN** MUST 仅返回该用户（token 中 sub 字段）的时间线数据

#### Scenario: Worker 认证（共享密钥）
- **WHEN** Worker 通过共享密钥认证请求时间线
- **THEN** MUST 允许查询任意 user_id 的时间线（通过 query parameter 指定）

#### Scenario: 未认证请求
- **WHEN** 请求未携带有效认证信息
- **THEN** MUST 返回 401

### Requirement: 时间线重建 API
Vault SHALL 提供内部 API 接收时间线重建请求。

#### Scenario: 重建某日时间线
- **WHEN** POST `/timeline/rebuild`，body 包含 `user_id` 和 `date`（YYYY-MM-DD）
- **THEN** Vault MUST 扫描该日的 audio metadata（`{user_id}/audio/{YYYY}/{MMDD}/` 下所有 .json）和 conversations（匹配该日 conv_id 的目录），重新生成时间线文件
- **THEN** 返回 202 Accepted

#### Scenario: 重建全部时间线
- **WHEN** POST `/timeline/rebuild`，body 包含 `user_id`，不含 `date`
- **THEN** Vault MUST 扫描该用户全部 audio 和 conversations 目录，重建所有时间线文件
- **THEN** 返回 202 Accepted

#### Scenario: 重建认证
- **WHEN** 调用重建 API
- **THEN** MUST 仅接受 Worker 认证（共享密钥）或管理员认证

### Requirement: 时间线增强 API
Vault SHALL 提供内部 API 接收 Worker 的时间线增强数据。

#### Scenario: 接收增强数据
- **WHEN** POST `/internal/timeline/enhance`，body 包含 `user_id`、`base_name`、`conv_id`、`effective_duration_ms`、`silence_ratio`、`speaker_count`、`speakers`
- **THEN** Vault MUST 找到对应日期的时间线文件，更新匹配 base_name 的 segment 的增强字段，status 更新为 `processed`，递增 version

#### Scenario: segment 不存在
- **WHEN** 时间线文件中找不到匹配 base_name 的 segment
- **THEN** MUST 返回 404

#### Scenario: 时间线文件不存在
- **WHEN** 对应日期的时间线文件不存在
- **THEN** MUST 返回 404，Worker 可通过 rebuild 修复

### Requirement: 全天 SRT 导出 API
Vault SHALL 提供 API 将指定日期的所有音频 SRT 合并为全天时间偏移的 SRT 文件。

#### Scenario: 导出全天 SRT
- **WHEN** GET `/timeline/{date}/srt`（date 格式 YYYY-MM-DD），已认证用户
- **THEN** MUST 扫描 `{user_id}/audio/{YYYY}/{MMDD}/` 下所有 `.json` 元数据文件
- **THEN** MUST 按 `sessionStartTime` 排序各会话
- **THEN** 对每个会话的每个 segment，MUST 读取对应的 `.srt` 文件（命名规则：`{baseName}_{segmentIndex:02d}.srt`，或 `{baseName}.srt` 作为后备）
- **THEN** MUST 以 `sessionStartTime`（UTC ISO 8601，取自 audio JSON 元数据）转换为本地时区后，相对当天本地 00:00:00 的偏移量，加上 segment 在会话内的累积时长偏移，重新计算每条 SRT 条目的绝对时间戳
- **THEN** MUST NOT 使用文件名（base_name）推算时间偏移，MUST 以 audio JSON 中的 `sessionStartTime` 为唯一时间来源
- **THEN** MUST 将所有条目按时间排序、重新编号，合并为一个完整的 SRT 文件
- **THEN** 响应 MUST 为 `text/plain; charset=utf-8`，并包含 `Content-Disposition: attachment; filename="{date}.srt"` 头

#### Scenario: 无音频数据
- **WHEN** 指定日期不存在音频目录或无任何 JSON 元数据
- **THEN** MUST 返回 404

#### Scenario: 无 SRT 内容
- **WHEN** 指定日期有音频元数据但所有 segment 均无 SRT 文件或内容为空
- **THEN** MUST 返回 404

#### Scenario: 认证
- **WHEN** JWT 认证用户请求全天 SRT
- **THEN** MUST 仅返回该用户的 SRT 数据
- **WHEN** Worker 通过共享密钥认证请求
- **THEN** MUST 允许通过 `user_id` query parameter 指定用户

### Requirement: AI 对话分段 API
Vault SHALL 提供 API 使用 LLM 对全天 SRT 进行对话分段。

#### Scenario: 查询 AI 分段结果
- **WHEN** GET `/timeline/{date}/ai-split`，已认证用户
- **THEN** 如果存在缓存且 SRT 未变化，MUST 返回缓存结果（`cached: true`）
- **THEN** 如果无缓存或 SRT 已变化，MUST 返回 404

#### Scenario: 生成 AI 分段
- **WHEN** POST `/timeline/{date}/ai-split`，已认证用户
- **THEN** MUST 读取全天 SRT，调用 LLM 识别对话/会议/活动段落
- **THEN** 返回 JSON 包含 `segments` 数组，每个 segment 包含 start_time、end_time、title、summary、duration_minutes、category、key_topics
- **THEN** MUST 将结果持久化为 `{user_id}/timeline/{YYYY}/{MMDD}.ai_split.json`

#### Scenario: 强制重新生成
- **WHEN** POST `/timeline/{date}/ai-split?force=true`
- **THEN** MUST 忽略缓存，重新调用 LLM 生成

### Requirement: AI 分段缓存失效策略
AI 分段缓存 SHALL 在 SRT 内容变化时自动失效。

#### Scenario: 缓存有效性判定
- **WHEN** 判定 ai_split.json 缓存是否有效
- **THEN** MUST 计算当前 SRT 文件的 MD5 hash
- **THEN** MUST 与缓存中记录的 `srt_hash` 比较，不一致则缓存失效
- **THEN** 对于旧缓存（无 `srt_hash` 字段），MUST 回退到 `srt_size` 字节数比较

#### Scenario: 缓存不存在
- **WHEN** ai_split.json 文件不存在
- **THEN** MUST 视为缓存未命中，需重新生成

#### Scenario: SRT 文件不存在
- **WHEN** 当天无 SRT 文件
- **THEN** 生成时 MUST 返回错误提示用户先生成 SRT
- **THEN** 查询缓存时，若缓存存在则仍可返回（SRT 被删不影响已有结果）
