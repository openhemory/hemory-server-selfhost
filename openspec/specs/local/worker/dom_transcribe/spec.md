# spec.local.worker.dom_transcribe

> 语音转写 — 时间线增强扩展

## ADDED Requirements

### Requirement: 转写完成后触发时间线增强
Worker SHALL 在转写结果成功提交到 Vault 后，提取时间线增强数据并通知 Vault 更新时间线。

#### Scenario: 提交转写后调用时间线增强
- **WHEN** Worker 成功调用 `POST /ingest/transcription` 提交转写结果
- **THEN** Worker MUST 从 SRT 内容中提取以下数据：
  - `effective_duration_ms`：所有 utterance 的有效时长之和
  - `silence_ratio`：1 - (effective_duration_ms / total_duration_ms)
  - `speaker_count`：不同 `[spk_NN]` 标签的数量
  - `speakers`：说话人标签列表
- **THEN** Worker MUST 调用 Vault 的 `POST /internal/timeline/enhance` 提交增强数据

#### Scenario: 时间线增强调用失败
- **WHEN** 调用 Vault timeline enhance API 失败（网络错误、Vault 不可用等）
- **THEN** Worker MUST 记录警告日志并继续执行
- **THEN** MUST NOT 将任务标记为失败（时间线增强是可选的增值操作）
- **THEN** 可通过后续 rebuild 操作修复
