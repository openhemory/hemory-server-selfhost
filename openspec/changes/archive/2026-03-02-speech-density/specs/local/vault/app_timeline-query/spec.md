# spec.local.vault.app_timeline-query

> 时间线查询 API — 新增 density_generated_at 字段

## MODIFIED Requirements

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
