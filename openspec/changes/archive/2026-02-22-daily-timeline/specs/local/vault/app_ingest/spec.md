# spec.local.vault.app_ingest

> 数据摄入编排 — 时间线相关扩展

## MODIFIED Requirements

### Requirement: 后处理链编排
vault SHALL 在转写数据摄入完成后，自动编排异步后处理链：声纹匹配 → 摘要生成 → 上下文生成 → 时间线增强。

#### Scenario: 后处理链触发
- **WHEN** 转写数据成功写入文件系统和索引
- **THEN** MUST 异步触发后处理链，摄入接口立即返回（不等待后处理完成）

#### Scenario: 后处理链顺序
- **WHEN** 后处理链执行
- **THEN** MUST 按顺序执行：声纹匹配 → 摘要生成 → 上下文生成 → 时间线增强（时间线增强依赖声纹匹配结果以获取说话人姓名）

#### Scenario: 后处理步骤独立
- **WHEN** 后处理链中某一步骤失败
- **THEN** MUST 记录错误并跳过该步骤，继续执行后续步骤（如声纹失败仍可生成摘要，时间线增强使用 spk_NN 标签）

#### Scenario: 后处理链状态查询
- **WHEN** 请求 GET `/ingest/status/{conv_id}`
- **THEN** MUST 返回该会话的后处理链状态：各步骤（voiceprint/summary/context/timeline）的状态（pending/processing/completed/failed/skipped）

#### Scenario: 后处理步骤重试
- **WHEN** 请求 POST `/ingest/retry/{conv_id}/{step}`（step = voiceprint/summary/context/timeline）
- **THEN** MUST 重新执行指定步骤

## ADDED Requirements

### Requirement: 音频 finalize 触发基础时间线生成
vault SHALL 在音频上传 finalize 成功后触发基础时间线生成。

#### Scenario: finalize 后生成基础时间线
- **WHEN** `POST /ingest/audio/{user_id}/{base_name}/finalize` 成功将 processing.status 设为 pending
- **THEN** MUST 调用时间线生成模块，从 audio metadata 提取时间信息，生成或更新该日的时间线文件
- **THEN** 时间线生成失败 MUST NOT 影响 finalize 接口的返回结果

#### Scenario: finalize 幂等时不重复生成
- **WHEN** finalize 接口检测到 processing.status 已为 pending（幂等调用）
- **THEN** MUST NOT 重复生成时间线 segment

### Requirement: 时间线增强步骤
vault 后处理链 SHALL 包含时间线增强步骤，在声纹匹配完成后更新时间线数据。

#### Scenario: 时间线增强执行
- **WHEN** 后处理链执行到时间线增强步骤（声纹匹配完成后）
- **THEN** MUST 从 conv.srt 计算 effective_duration_ms 和 silence_ratio
- **THEN** MUST 从 speakers.json 读取说话人信息（含声纹匹配后的姓名）
- **THEN** MUST 更新对应日期时间线文件中匹配 base_name 的 segment，status 设为 processed

#### Scenario: 时间线增强失败
- **WHEN** 时间线增强步骤失败
- **THEN** MUST 记录错误，时间线 segment 保持 uploaded 状态
- **THEN** MUST NOT 影响后处理链的整体状态（时间线增强是最后一步）
