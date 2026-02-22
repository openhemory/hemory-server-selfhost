# spec.local.worker.dom_timeline-enhancement

> Worker 在音频处理完成后增强时间线数据（说话人、有效时长、静音比例）

## Dependencies

- `spec.domain.sync.timeline-data-model`
- `spec.local.worker.dom_transcribe`

## ADDED Requirements

### Requirement: 转写完成后触发时间线增强
Worker SHALL 在转写结果成功提交到 Vault 后，调用 Vault API 增强该录音会话的时间线数据。

#### Scenario: 增强时间线 segment
- **WHEN** Worker 成功调用 `POST /ingest/transcription` 提交转写结果
- **THEN** Worker MUST 调用 Vault 的 `POST /internal/timeline/enhance`，携带以下增强数据：
  - `user_id`：用户标识
  - `base_name`：音频会话标识
  - `conv_id`：conversation ID（`conv_{base_name}`）
  - `effective_duration_ms`：有效录音时长（去除静音）
  - `silence_ratio`：静音占比
  - `speaker_count`：说话人数量
  - `speakers`：说话人名称列表

#### Scenario: 增强失败不阻塞主流程
- **WHEN** 调用 Vault timeline enhance API 失败
- **THEN** Worker MUST 记录错误日志并继续执行后续任务
- **THEN** 时间线 segment 保持 `uploaded` 状态，可通过 rebuild 修复

### Requirement: 从 SRT 和 speakers 提取增强数据
Worker SHALL 从转写结果中提取时间线增强所需的数据。

#### Scenario: 计算有效录音时长
- **WHEN** 提取增强数据
- **THEN** MUST 从 SRT 的时间戳计算有效录音时长：所有 utterance 的 (end_ms - start_ms) 之和
- **THEN** `effective_duration_ms` MUST 为该值

#### Scenario: 计算静音比例
- **WHEN** 提取增强数据
- **THEN** `silence_ratio` MUST 等于 `1 - (effective_duration_ms / total_duration_ms)`
- **THEN** 值 MUST 在 0.0 到 1.0 之间

#### Scenario: 提取说话人信息
- **WHEN** 提取增强数据
- **THEN** `speaker_count` MUST 等于 SRT 中不同 `[spk_NN]` 标签的数量
- **THEN** `speakers` 数组 MUST 包含所有说话人：已通过声纹识别的用姓名，未识别的用原始 `spk_NN` 标签

#### Scenario: 后处理链完成后提取说话人姓名
- **WHEN** Vault 后处理链（声纹匹配）完成后增强时间线
- **THEN** speakers 数组 MUST 使用声纹匹配后的姓名（从 speakers.json 读取）
