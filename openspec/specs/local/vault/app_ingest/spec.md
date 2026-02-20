# spec.local.vault.app_ingest

> 数据摄入编排，接收 Worker 的原始转写结果，触发 vault 内部后处理链（声纹→摘要→上下文）

## ADDED Requirements

### Requirement: 音频文件摄入
vault SHALL 提供 HTTP 接口接收 Watch App 上传的音频文件（ADTS 格式）。

#### Scenario: 接收音频文件
- **WHEN** Watch App POST `/ingest/audio`，multipart/form-data 包含 file（.aac 文件）、user_id、conv_id、segment_index、recorded_at、duration_ms、source
- **THEN** vault MUST：
  1. 验证文件格式为 ADTS（audio/aac 或 audio/aacp）
  2. 创建会话目录 `conversations/YYYYMM/conv_xxx/`（如不存在）
  3. 保存音频文件为 `audio_00.aac`、`audio_01.aac`（按 segment_index）
  4. 更新 meta.json 记录音频段信息
  5. 返回 201

#### Scenario: 向后兼容 M4A 格式
- **WHEN** 接收到 `.m4a` 文件（历史遗留）
- **THEN** vault MUST 接受并保存为 `audio_XX.m4a`
- **THEN** 后续处理链 MUST 同时支持 `.aac` 和 `.m4a` 输入

### Requirement: 转写数据摄入
vault SHALL 提供 HTTP 接口接收 Worker 完成的原始转写数据，写入文件系统并触发后处理链。

#### Scenario: 接收原始转写结果
- **WHEN** Worker POST `/ingest/transcription`，payload 包含 conv_id（`conv_YYYYMMDD_HHmmss` 格式）、recorded_at、source、duration_ms、srt_content、language、audio_path（原始音频引用路径，.aac 或 .m4a）
- **THEN** vault MUST：
  1. 创建会话目录 `conversations/YYYYMM/conv_xxx/`
  2. 写入 `conv.srt`（SRT 原文，保持 `[spk_NN]` 标签）
  3. 从 SRT 解析生成初始 `speakers.json`（name/voiceprint_id 为 null）
  4. 写入 `meta.json`
  5. 更新 index.db（conversations + utterances + FTS5）
  6. 返回 201
  7. 异步触发后处理链

#### Scenario: 幂等写入
- **WHEN** Worker 因重试对同一 conv_id 重复提交
- **THEN** vault MUST 幂等处理：若会话目录已存在且 conv.srt 内容一致则返回 200

#### Scenario: 参数校验失败
- **WHEN** 请求缺少必要字段或 conv_id 格式不合法
- **THEN** vault MUST 返回 422

#### Scenario: 写入原子性
- **WHEN** 文件写入或索引更新过程中发生错误
- **THEN** vault MUST 清理已写入的部分文件，回滚 index.db 事务，返回 500

### Requirement: 后处理链编排
vault SHALL 在转写数据摄入完成后，自动编排异步后处理链：声纹匹配 → 摘要生成 → 上下文生成。

#### Scenario: 后处理链触发
- **WHEN** 转写数据成功写入文件系统和索引
- **THEN** MUST 异步触发后处理链，摄入接口立即返回（不等待后处理完成）

#### Scenario: 后处理链顺序
- **WHEN** 后处理链执行
- **THEN** MUST 按顺序执行：声纹匹配 → 摘要生成 → 上下文生成（后续步骤依赖前序结果）

#### Scenario: 后处理步骤独立
- **WHEN** 后处理链中某一步骤失败
- **THEN** MUST 记录错误并跳过该步骤，继续执行后续步骤（如声纹失败仍可生成摘要，只是使用 spk_NN 而非姓名）

#### Scenario: 后处理链状态查询
- **WHEN** 请求 GET `/ingest/status/{conv_id}`
- **THEN** MUST 返回该会话的后处理链状态：各步骤（voiceprint/summary/context）的状态（pending/processing/completed/failed/skipped）

#### Scenario: 后处理步骤重试
- **WHEN** 请求 POST `/ingest/retry/{conv_id}/{step}`（step = voiceprint/summary/context）
- **THEN** MUST 重新执行指定步骤

### Requirement: 声纹匹配步骤
vault 后处理链 SHALL 包含声纹匹配步骤，调用 dom_voiceprint 能力。

#### Scenario: 声纹匹配执行
- **WHEN** 后处理链执行到声纹匹配步骤
- **THEN** MUST 调用 dom_voiceprint 对该会话执行声纹匹配，更新 speakers.json 和 index.db

#### Scenario: 声纹匹配被禁用
- **WHEN** 配置 `voiceprint_enabled: false`
- **THEN** MUST 跳过声纹匹配步骤，状态标记为 skipped

### Requirement: 摘要生成步骤
vault 后处理链 SHALL 包含摘要生成步骤，调用 dom_summarize 能力。

#### Scenario: 摘要生成执行
- **WHEN** 后处理链执行到摘要生成步骤（声纹匹配完成后）
- **THEN** MUST 调用 dom_summarize 生成摘要，写入 summary.md

#### Scenario: 摘要生成被禁用
- **WHEN** 配置 `summarize_enabled: false`
- **THEN** MUST 跳过摘要生成步骤，状态标记为 skipped

### Requirement: 上下文生成步骤
vault 后处理链 SHALL 包含上下文生成步骤，调用 dom_summarize 能力。

#### Scenario: 上下文生成执行
- **WHEN** 后处理链执行到上下文生成步骤（摘要生成完成后）
- **THEN** MUST 调用 dom_summarize 生成会话级 hemory.md

#### Scenario: 上下文生成被禁用
- **WHEN** 配置 `summarize_enabled: false`
- **THEN** MUST 跳过上下文生成步骤，状态标记为 skipped

### Requirement: Agent 结果摄入
vault SHALL 提供 HTTP 接口接收 Agent 生成的结果文件。

#### Scenario: 接收 Agent 结果
- **WHEN** POST `/ingest/agent-result`，payload 包含 conv_id、agent_name、content、file_ext
- **THEN** vault MUST 写入 `conv_xxx/agents/{agent_name}_{sequence}.{ext}`，sequence 自动递增

#### Scenario: 会话不存在
- **WHEN** conv_id 在 vault 中不存在
- **THEN** vault MUST 返回 404

### Requirement: 摄入接口认证
vault 的摄入接口 SHALL 仅接受来自可信内部服务的请求。

#### Scenario: 私有部署认证
- **WHEN** vault 运行在私有部署模式
- **THEN** 摄入接口 MUST 通过共享密钥（`ingest_secret`）验证请求

#### Scenario: 无认证请求
- **WHEN** 请求未携带有效认证信息
- **THEN** vault MUST 返回 401

### Requirement: 健康检查
vault SHALL 提供健康检查端点。

#### Scenario: 健康检查
- **WHEN** GET `/health`
- **THEN** vault MUST 返回 200，包含 index.db 状态、文件系统可写状态、声纹模型加载状态、会话总数

#### Scenario: 存储不可用
- **WHEN** 文件系统不可写或 index.db 无法访问
- **THEN** 健康检查 MUST 返回 503
