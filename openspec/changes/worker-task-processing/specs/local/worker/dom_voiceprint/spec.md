# spec.local.worker.dom_voiceprint

> 声纹处理：WeSpeaker 推理、embedding 提取、说话人分离

## ADDED Requirements

### Requirement: Worker SHALL 使用 WeSpeaker 提取说话人 embedding
Worker MUST 使用 WeSpeaker 模型从音频中提取每个说话人的声纹 embedding 向量。

#### Scenario: 模型加载
- **WHEN** Worker 启动时
- **THEN** MUST 预加载 WeSpeaker 模型（voxceleb_resnet34），MUST NOT 在每次推理时重新加载

#### Scenario: embedding 提取
- **WHEN** Worker 处理音频的声纹识别步骤
- **THEN** MUST 对每个说话人的语音段提取 256 维 embedding 向量

#### Scenario: GPU 推理
- **WHEN** 系统有可用 GPU
- **THEN** MUST 使用 GPU 推理，MUST NOT 回退到 CPU

### Requirement: Worker SHALL 执行说话人分离（Speaker Diarization）
Worker MUST 将音频中的不同说话人分离，为每个语音段标注说话人标签。

#### Scenario: 说话人分离
- **WHEN** Worker 完成转写步骤
- **THEN** MUST 对转写结果中的每个语音段进行说话人分离，标注 `spk_00`、`spk_01` 等标签

#### Scenario: 单人音频
- **WHEN** 音频中只有一个说话人
- **THEN** MUST 标注所有语音段为 `spk_00`

#### Scenario: 多人音频
- **WHEN** 音频中有多个说话人
- **THEN** MUST 正确区分不同说话人，每个说话人分配唯一的 `spk_NN` 标签

### Requirement: Worker SHALL 与 Vault 声纹档案匹配
Worker MUST 将提取的 embedding 与 Vault 中用户的声纹档案进行匹配，识别已知说话人。

#### Scenario: 声纹匹配
- **WHEN** Worker 提取到说话人 embedding
- **THEN** MUST 调用 Vault 的声纹匹配接口（或本地匹配），将 embedding 与用户的 `voiceprints/registry.json` 中的已注册声纹比较

#### Scenario: 匹配成功
- **WHEN** embedding 与已注册声纹的相似度超过阈值（默认 0.68）
- **THEN** MUST 在 speakers.json 中记录匹配结果：`{"speaker_id": "spk_00", "name": "张三", "voiceprint_id": "vp_001"}`

#### Scenario: 匹配失败
- **WHEN** embedding 与所有已注册声纹的相似度均低于阈值
- **THEN** MUST 在 speakers.json 中记录：`{"speaker_id": "spk_00", "name": null, "voiceprint_id": null}`

#### Scenario: 声纹识别可选
- **WHEN** Worker 配置 `voiceprint_enabled=false`
- **THEN** MUST 跳过声纹识别步骤，所有说话人的 name 和 voiceprint_id 设为 null

### Requirement: Worker SHALL 输出声纹处理结果
Worker MUST 将声纹处理结果保存到临时目录，供结果组装步骤使用。

#### Scenario: 输出文件
- **WHEN** 声纹处理步骤完成
- **THEN** MUST 输出以下文件到 `{temp_dir}/{task_id}/`：
  - `speakers.json`：说话人映射（speaker_id → name/voiceprint_id）
  - `embeddings.json`：每个说话人的 embedding 向量（用于后续注册新声纹）

#### Scenario: 更新 SRT 标签
- **WHEN** 声纹匹配成功识别出已知说话人
- **THEN** MUST 在最终 SRT 中将 `[spk_NN]` 替换为 `[已知姓名]`（如 `[张三]`）
