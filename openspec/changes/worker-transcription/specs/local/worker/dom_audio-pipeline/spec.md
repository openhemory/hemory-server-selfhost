# spec.local.worker.dom_audio-pipeline

> Worker 音频处理流水线编排

## ADDED Requirements

### Requirement: Worker SHALL 按标准流水线顺序处理音频
Worker MUST 按以下顺序执行处理步骤：预处理 → 转写 → 声纹识别 → 结果组装。

#### Scenario: 流水线执行顺序
- **WHEN** Worker 开始处理任务
- **THEN** MUST 依次执行：1) 预处理（FFmpeg 转码、降噪、VAD），2) 转写（Whisper 推理），3) 声纹识别（WeSpeaker 推理），4) 结果组装（生成 SRT、speakers.json）

#### Scenario: 步骤依赖检查
- **WHEN** 某个步骤开始执行前
- **THEN** MUST 检查前置步骤是否成功完成，若失败则跳过当前步骤并标记任务失败

### Requirement: Worker SHALL 支持断点恢复
Worker MUST 在每个流水线步骤完成后保存中间结果，失败重试时从最后成功的步骤恢复。

#### Scenario: 保存中间结果
- **WHEN** 预处理步骤完成
- **THEN** MUST 将标准化音频（16kHz mono WAV）保存到临时目录 `{temp_dir}/{task_id}/preprocessed.wav`

#### Scenario: 断点恢复
- **WHEN** Worker 重试失败任务且临时目录存在 `preprocessed.wav`
- **THEN** MUST 跳过预处理步骤，直接从转写步骤开始

#### Scenario: 清理临时文件
- **WHEN** 任务成功完成或达到最大重试次数
- **THEN** MUST 删除临时目录 `{temp_dir}/{task_id}/`

### Requirement: Worker SHALL 处理长音频分片
Worker MUST 对超过 30 分钟的音频进行分片处理，避免内存溢出。

#### Scenario: 长音频检测
- **WHEN** 预处理步骤检测到音频时长超过 30 分钟
- **THEN** MUST 按 10 分钟切割音频，生成多个片段文件

#### Scenario: 分片转写
- **WHEN** 音频被切割为多个片段
- **THEN** MUST 依次对每个片段执行转写，生成独立的 SRT 片段

#### Scenario: 合并 SRT
- **WHEN** 所有片段转写完成
- **THEN** MUST 合并 SRT 片段，调整时间戳偏移，生成完整的 SRT 文件

### Requirement: Worker SHALL 记录流水线执行日志
Worker MUST 记录每个步骤的开始时间、结束时间、耗时、状态，便于性能分析和故障排查。

#### Scenario: 步骤开始日志
- **WHEN** 流水线步骤开始执行
- **THEN** MUST 记录 INFO 级别日志：`[task_id] Step <step_name> started`

#### Scenario: 步骤完成日志
- **WHEN** 流水线步骤成功完成
- **THEN** MUST 记录 INFO 级别日志：`[task_id] Step <step_name> completed in <duration>s`

#### Scenario: 步骤失败日志
- **WHEN** 流水线步骤失败
- **THEN** MUST 记录 ERROR 级别日志：`[task_id] Step <step_name> failed: <error_message>`，包含完整堆栈信息

### Requirement: Worker SHALL 监控内存使用
Worker MUST 在处理任务前检查可用内存，不足时拒绝接收新任务。

#### Scenario: 内存检查
- **WHEN** Worker 准备开始处理新任务
- **THEN** MUST 检查系统可用内存，若低于 2GB 则暂停接收新任务，等待现有任务完成

#### Scenario: 内存溢出保护
- **WHEN** 处理任务期间内存使用超过 80%
- **THEN** MUST 记录警告日志，尝试释放临时文件，若仍超过 90% 则终止当前任务并标记失败
