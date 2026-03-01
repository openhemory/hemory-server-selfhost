# spec.local.worker.dom_transcribe

> 语音转写：Whisper 推理、SRT 生成、时间戳对齐

## ADDED Requirements

### Requirement: Worker SHALL 使用 faster-whisper 进行语音转写
Worker MUST 使用 faster-whisper（而非原版 whisper）进行语音识别，生成带时间戳的转写文本。

#### Scenario: 模型加载
- **WHEN** Worker 启动时
- **THEN** MUST 预加载 faster-whisper 模型（默认 large-v3），MUST NOT 在每次推理时重新加载

#### Scenario: 模型选择
- **WHEN** Worker 配置 `whisper_model=medium`
- **THEN** MUST 使用 medium 模型（适用于资源受限场景）

#### Scenario: GPU 推理
- **WHEN** 系统有可用 GPU
- **THEN** MUST 使用 GPU 推理（`device="cuda"`），MUST NOT 回退到 CPU

#### Scenario: CPU 推理
- **WHEN** 系统无可用 GPU 且配置 `allow_cpu=true`
- **THEN** MUST 使用 CPU 推理（`device="cpu"`），记录 WARNING 日志

### Requirement: Worker SHALL 生成标准 SRT 格式输出
Worker MUST 将转写结果格式化为标准 SRT 文件，包含时间戳和说话人标注。

#### Scenario: SRT 格式
- **WHEN** 转写完成
- **THEN** MUST 生成标准 SRT 格式：
```srt
1
00:00:00,000 --> 00:00:05,000
[spk_00] 这是第一句话。

2
00:00:05,500 --> 00:00:10,000
[spk_01] 这是第二句话。
```

#### Scenario: 时间戳精度
- **WHEN** 生成 SRT 时间戳
- **THEN** MUST 精确到毫秒（`HH:MM:SS,mmm` 格式）

#### Scenario: 编码
- **WHEN** 写入 SRT 文件
- **THEN** MUST 使用 UTF-8 编码

### Requirement: Worker SHALL 支持多语言转写
Worker MUST 支持自动语言检测和指定语言转写。

#### Scenario: 自动语言检测
- **WHEN** Worker 未指定语言（`language=auto`，默认）
- **THEN** MUST 使用 faster-whisper 的自动语言检测功能

#### Scenario: 指定语言
- **WHEN** Worker 配置 `language=zh`
- **THEN** MUST 强制使用中文模式转写，跳过语言检测

#### Scenario: 语言检测结果
- **WHEN** 转写完成
- **THEN** MUST 在结果中包含检测到的语言代码（如 `zh`、`en`、`ja`）

### Requirement: Worker SHALL 处理转写失败
Worker MUST 优雅处理转写过程中的错误。

#### Scenario: 模型推理失败
- **WHEN** faster-whisper 推理过程中抛出异常
- **THEN** MUST 记录 ERROR 日志（包含完整堆栈），标记步骤失败，进入重试流程

#### Scenario: 空音频
- **WHEN** 输入音频无有效语音段（VAD 结果为空）
- **THEN** MUST 生成空 SRT 文件，标记步骤成功，MUST NOT 视为失败

#### Scenario: 超长音频分片
- **WHEN** 音频已被预处理步骤切割为多个片段
- **THEN** MUST 依次对每个片段执行转写，合并结果时调整时间戳偏移
