# spec.local.worker.dom_preprocess

> 音频预处理：FFmpeg 转码、降噪、VAD 切割、格式标准化(16kHz/mono)

## ADDED Requirements

### Requirement: Worker SHALL 将输入音频转换为标准格式
Worker MUST 使用 FFmpeg 将任意输入格式（ADTS .aac、M4A、WAV、MP3）转换为 16kHz mono WAV，作为后续处理的统一输入。

#### Scenario: ADTS 转码
- **WHEN** Worker 接收到 `.aac`（ADTS）格式音频
- **THEN** MUST 使用 FFmpeg 转换为 16kHz、单声道、16-bit PCM WAV 文件

#### Scenario: M4A 转码
- **WHEN** Worker 接收到 `.m4a` 格式音频
- **THEN** MUST 使用 FFmpeg 转换为 16kHz、单声道、16-bit PCM WAV 文件

#### Scenario: WAV 直通
- **WHEN** Worker 接收到已经是 16kHz mono WAV 的音频
- **THEN** MUST 跳过转码步骤，直接使用原文件

#### Scenario: 不支持的格式
- **WHEN** Worker 接收到不支持的音频格式
- **THEN** MUST 标记任务失败，记录错误信息 `Unsupported audio format: <ext>`

### Requirement: Worker SHALL 对音频进行降噪处理
Worker MUST 对标准化后的音频进行降噪，提升转写质量。

#### Scenario: 降噪处理
- **WHEN** Worker 完成格式转换
- **THEN** MUST 使用降噪算法（如 noisereduce 或 FFmpeg 的 afftdn 滤镜）处理音频

#### Scenario: 降噪可选
- **WHEN** Worker 配置 `denoise_enabled=false`
- **THEN** MUST 跳过降噪步骤

#### Scenario: 降噪质量保证
- **WHEN** 降噪处理完成
- **THEN** MUST NOT 引入明显的音频失真，人声清晰度 MUST 不低于原始音频

### Requirement: Worker SHALL 使用 VAD 检测有效语音段
Worker MUST 使用 Silero VAD 检测音频中的有效语音段，过滤静音和噪声。

#### Scenario: VAD 检测
- **WHEN** Worker 完成降噪处理
- **THEN** MUST 使用 Silero VAD 模型检测语音活动区间，输出时间戳列表 `[(start_ms, end_ms), ...]`

#### Scenario: 全静音音频
- **WHEN** VAD 检测到音频中无有效语音段
- **THEN** MUST 标记任务完成，生成空 SRT 文件，MUST NOT 视为失败

#### Scenario: VAD 阈值配置
- **WHEN** Worker 配置 `vad_threshold=0.5`（默认）
- **THEN** MUST 使用该阈值判断语音活动，阈值越高越严格

### Requirement: Worker SHALL 输出预处理结果
Worker MUST 将预处理结果保存到临时目录，供后续步骤使用。

#### Scenario: 输出文件
- **WHEN** 预处理步骤完成
- **THEN** MUST 输出以下文件到 `{temp_dir}/{task_id}/`：
  - `preprocessed.wav`：标准化后的音频（16kHz mono WAV）
  - `vad_segments.json`：VAD 检测结果 `[{"start_ms": 0, "end_ms": 5000}, ...]`

#### Scenario: 输出验证
- **WHEN** 预处理步骤完成
- **THEN** MUST 验证 `preprocessed.wav` 的采样率为 16000Hz、声道数为 1、位深为 16-bit
