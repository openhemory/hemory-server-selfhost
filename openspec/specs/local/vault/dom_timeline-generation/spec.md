# spec.local.vault.dom_timeline-generation

> Vault 在音频上传 finalize 后生成基础时间线数据

## Dependencies

- `spec.domain.sync.timeline-data-model`
- `spec.local.vault.inf_storage`

## ADDED Requirements

### Requirement: finalize 触发基础时间线生成
Vault SHALL 在音频上传 finalize 成功后，自动生成或更新该日的基础时间线数据。

#### Scenario: 首次生成某日时间线
- **WHEN** `POST /ingest/audio/{user_id}/{base_name}/finalize` 成功，且该日时间线文件不存在
- **THEN** Vault MUST 创建 `{user_id}/timeline/{YYYY}/{MMDD}.json`，包含一个 status=uploaded 的 segment

#### Scenario: 追加 segment 到已有时间线
- **WHEN** finalize 成功，且该日时间线文件已存在（同一天有多个录音会话）
- **THEN** Vault MUST 将新 segment 追加到 segments 数组，按 start_time 排序，递增 version

#### Scenario: 幂等生成
- **WHEN** 同一 base_name 的 finalize 被重复调用
- **THEN** Vault MUST 幂等处理：若该 base_name 的 segment 已存在，更新而非重复添加

### Requirement: 从 audio metadata 提取时间线信息
基础时间线生成 SHALL 从音频会话的 metadata JSON 中提取时间信息。

#### Scenario: 提取 start_time 和 duration
- **WHEN** 生成基础时间线 segment
- **THEN** MUST 从 audio metadata 的 `sessionStartTime` 提取 `start_time`（转为 HH:mm:ss）
- **THEN** MUST 从 segments 数组的 duration 字段累加计算总 `duration_ms`
- **THEN** MUST 计算 `end_time` = start_time + duration_ms

#### Scenario: duration 缺失
- **WHEN** audio metadata 中某些 segment 的 duration 为 null
- **THEN** MUST 使用 fileSize 估算时长（基于 48kbps bitrate），`end_time` 为估算值

#### Scenario: 提取 segment_count
- **WHEN** 生成基础时间线 segment
- **THEN** `segment_count` MUST 等于 audio metadata 中 segments 数组的长度

### Requirement: 时间线文件原子写入
时间线文件的写入 SHALL 使用文件锁确保并发安全。

#### Scenario: 并发 finalize 同一天
- **WHEN** 两个不同 base_name 的 finalize 同时触发，且属于同一天
- **THEN** MUST 使用文件锁（fcntl.LOCK_EX）确保时间线文件的读-改-写操作原子性
- **THEN** 两个 segment MUST 都正确写入，不丢失

#### Scenario: 写入失败不影响 finalize
- **WHEN** 时间线文件写入失败（磁盘满、权限错误等）
- **THEN** finalize 接口 MUST 仍然返回成功（时间线是派生数据，不阻塞主流程）
- **THEN** MUST 记录错误日志，后续可通过 rebuild 修复
