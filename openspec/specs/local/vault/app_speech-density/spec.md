# spec.local.vault.app_speech-density

> Vault 说话密度计算与查询 API — 解析全日 SRT、5 分钟桶聚合、字数统计、密度归一化、结果持久化与缓存

## Dependencies

- `spec.local.vault.app_timeline-query`

## ADDED Requirements

### Requirement: 说话密度查询 API
Vault SHALL 提供 API 从已持久化的全日 SRT 计算并返回说话密度数据。

#### Scenario: 查询某日说话密度
- **WHEN** GET `/timeline/{date}/speech-density`（date 格式 YYYY-MM-DD），已认证用户
- **THEN** MUST 读取 `{user_id}/timeline/{YYYY}/{MMDD}.srt` 并计算密度
- **THEN** 响应 MUST 为 JSON，包含 `date`、`bucket_size_minutes`、`max_char_count`、`buckets` 字段
- **THEN** `bucket_size_minutes` MUST 为 5
- **THEN** `buckets` MUST 为数组，每个元素包含 `minute`（当天 00:00 起的分钟偏移）、`char_count`（有效字符数）、`density`（0.0~1.0 归一化值）
- **THEN** `buckets` MUST 只包含 `char_count > 0` 的桶，空桶省略

#### Scenario: SRT 未生成
- **WHEN** 指定日期的 `{MMDD}.srt` 不存在
- **THEN** MUST 返回 404

#### Scenario: SRT 内容为空
- **WHEN** SRT 文件存在但无有效条目
- **THEN** MUST 返回 404

#### Scenario: 认证
- **WHEN** JWT 认证用户请求说话密度
- **THEN** MUST 仅返回该用户的数据
- **WHEN** Worker 通过共享密钥认证请求
- **THEN** MUST 允许通过 `user_id` query parameter 指定用户

### Requirement: 密度计算规则
Vault SHALL 按固定 5 分钟窗口聚合 SRT 条目的字数。

#### Scenario: 桶归属
- **WHEN** SRT 条目的起始时间戳为 T 毫秒（相对当天本地 00:00）
- **THEN** MUST 将该条目归入 `bucket_index = floor(T / 300_000)` 对应的桶
- **THEN** 桶的 `minute` 值 MUST 为 `bucket_index * 5`
- **THEN** SRT 中的时间戳 MUST 基于 audio JSON 中 `sessionStartTime`（UTC）转本地时间后的偏移，不得依赖文件名推算

#### Scenario: 字数统计
- **WHEN** 统计 SRT 条目的有效字符数
- **THEN** MUST 对 CJK 等表意文字（Unicode category `Lo`）逐字计数
- **THEN** MUST 对非 CJK 文本按空格分词计数（每个词算 1）
- **THEN** MUST 去除标点符号和空白字符后再统计

#### Scenario: 密度归一化
- **WHEN** 全日所有桶的字数统计完成
- **THEN** 每个桶的 `density` MUST 为 `char_count / max_char_count`，其中 `max_char_count` 为全日所有桶中最大的 `char_count`
- **THEN** `max_char_count` MUST 包含在响应顶层字段中

### Requirement: 密度数据持久化与缓存
Vault SHALL 将计算结果持久化到磁盘，避免重复计算。

#### Scenario: 首次计算
- **WHEN** 请求密度数据且 `{MMDD}.density.json` 不存在
- **THEN** MUST 从 SRT 计算密度，写入 `{user_id}/timeline/{YYYY}/{MMDD}.density.json`
- **THEN** MUST 更新 timeline JSON 的 `density_generated_at` 字段为当前 UTC 时间（ISO 8601）

#### Scenario: 缓存命中
- **WHEN** `{MMDD}.density.json` 存在且 timeline JSON 的 `density_generated_at >= srt_generated_at`
- **THEN** MUST 直接读取并返回缓存的 `.density.json`，不重新计算

#### Scenario: 缓存失效
- **WHEN** `srt_generated_at > density_generated_at` 或 `density_generated_at` 不存在
- **THEN** MUST 重新从 SRT 计算密度，覆盖写入 `.density.json`，更新 `density_generated_at`
