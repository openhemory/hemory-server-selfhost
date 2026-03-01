## ADDED Requirements

### Requirement: iPhone 录音生命周期管理
iPhoneRecordingViewModel SHALL 管理 iPhone 端录音的完整生命周期，包括开始、暂停、恢复、停止。

#### Scenario: 开始录音
- **WHEN** 用户点击录音按钮
- **THEN** MUST 请求麦克风权限（`AVAudioApplication.requestRecordPermission`）
- **THEN** 权限被拒绝时 MUST 抛出错误并提示用户到设置中开启
- **THEN** MUST 配置 `AVAudioSession`（category: `.playAndRecord`, options: `[.defaultToSpeaker, .allowBluetooth]`）
- **THEN** MUST 调用 `AVAudioSession.setActive(true)`
- **THEN** MUST 创建临时文件（`_` 前缀）并启动 `AVAudioRecorder`
- **THEN** MUST 设置 `isRecording = true`、`isPreparing = false`
- **THEN** MUST 启动计时器（每秒更新 `elapsedSeconds`）
- **THEN** MUST 启动音频电平采样定时器（每 250ms 调用 `updateMeters()` 并更新 `AudioMeter.level`）
- **THEN** `AudioMeter` MUST 是独立的非 ObservableObject 类，内部使用 `CurrentValueSubject<Float, Never>` 存储电平值，不触发 ViewModel 的 `objectWillChange`
- **THEN** MUST 启动电量检查定时器（每 30 秒）
- **THEN** MUST 写入会话元数据 JSON（`RecordingSessionMetadata`）

#### Scenario: 开始录音失败重试
- **WHEN** `AVAudioRecorder.record()` 返回 false 或抛出异常
- **THEN** MUST 删除失败留下的临时文件
- **THEN** MUST 使用递增延迟重试（1s, 2s, 3s），最多 3 次
- **THEN** 每次重试 MUST 回滚 `sessionSegmentIndex`
- **THEN** 3 次全部失败后 MUST 重置录音状态并提示用户

#### Scenario: 暂停录音
- **WHEN** 用户点击暂停按钮
- **THEN** MUST 调用 `audioRecorder.pause()`
- **THEN** MUST 停止计时器和音频电平采样定时器
- **THEN** MUST 重置 `AudioMeter.level` 为 -160
- **THEN** MUST 记录 `pauseStartTime` 用于计算暂停时长
- **THEN** MUST 设置 `isPaused = true`

#### Scenario: 恢复录音
- **WHEN** 用户点击恢复按钮（`isPaused = true` 时）
- **THEN** MUST 调用 `audioRecorder.record()`（AVAudioRecorder 的 record 方法在 pause 后调用即为恢复）
- **THEN** MUST 重启计时器，累加 `pausedDuration`
- **THEN** MUST 设置 `isPaused = false`

#### Scenario: 停止录音
- **WHEN** 用户点击停止按钮
- **THEN** MUST 停止计时器、音频电平采样定时器和电量检查定时器
- **THEN** MUST 调用 `audioRecorder.stop()`
- **THEN** MUST 在 `AVAudioRecorderDelegate.audioRecorderDidFinishRecording` 中执行 `finalizeRecording()`
- **THEN** `finalizeRecording()` MUST 检查录音时长，低于 10 秒则丢弃文件并显示提示（`showTooShortHint = true`）
- **THEN** 时长 ≥ 10 秒时 MUST 将临时文件移至正式位置（移除 `_` 前缀）
- **THEN** MUST 在后台线程计算 CRC32 校验和
- **THEN** MUST 将录音入队上传
- **THEN** MUST 在主线程立即重置 UI 状态（`isRecording = false`、`elapsedSeconds = 0`），确保 UI 100ms 内响应

#### Scenario: 取消录音
- **WHEN** 用户取消录音（如权限被拒后）
- **THEN** MUST 停止 `AVAudioRecorder`
- **THEN** MUST 删除临时文件
- **THEN** MUST 重置所有录音状态

### Requirement: 会话分段（Session Segments）
iPhoneRecordingViewModel SHALL 支持 30 分钟自动切分，生成独立的子录音文件。

#### Scenario: 会话标识与分段索引
- **WHEN** 新录音会话开始
- **THEN** MUST 生成 `sessionBaseFileName`（格式 `yyyyMMdd_HHmmss`）
- **THEN** MUST 初始化 `sessionSegmentIndex = 0`、`previousSegmentsDuration = 0`
- **THEN** MUST 记录 `sessionStartTime`

#### Scenario: 文件命名规则
- **WHEN** 创建录音文件
- **THEN** segment 0（主文件）命名为 `yyyyMMdd_HHmmss.aac`
- **THEN** segment 1+ 命名为 `yyyyMMdd_HHmmss_01.aac`、`yyyyMMdd_HHmmss_02.aac`，依次递增
- **THEN** 临时文件以 `_` 前缀标记（如 `_20260227_143000.aac`）

#### Scenario: 30 分钟自动切分
- **WHEN** `elapsedSeconds >= 1800`（30 分钟）
- **THEN** MUST 设置 `isSplittingSegment = true` 防止 delegate 干扰
- **THEN** MUST 停止当前录音并将已完成文件入队上传
- **THEN** MUST 设置 `splitCompletionHandler`，在 delegate 回调后（或 3 秒超时后）执行
- **THEN** MUST 在 1.0 秒延迟后递增 `sessionSegmentIndex` 并调用 `startRecording()` 创建下一段
- **THEN** MUST 累加 `previousSegmentsDuration`
- **THEN** MUST NOT deactivate 音频会话（避免后台无法重新激活）
- **THEN** 用户感知不到切分中断

#### Scenario: 累计时长显示
- **WHEN** 录音进行中发生自动切分
- **THEN** UI 显示的录音时长 MUST 为 `previousSegmentsDuration + elapsedSeconds`
- **THEN** MUST NOT 在切分时重置显示时长

### Requirement: ADTS 格式录音
iPhoneRecordingViewModel SHALL 使用 ADTS 格式录音，与 Watch App 保持一致。

#### Scenario: 录音格式配置
- **WHEN** 创建 `AVAudioRecorder` 实例
- **THEN** MUST 设置 `AVFormatIDKey: kAudioFormatMPEG4AAC`
- **THEN** MUST 设置 `AVAudioFileTypeKey: kAudioFileAAC_ADTSType`（ADTS 封装）
- **THEN** MUST 使用 `.aac` 文件扩展名
- **THEN** 编码参数：AAC-LC, 16kHz, mono, 48kbps

#### Scenario: ADTS 格式抗崩溃
- **WHEN** 录音过程中 App 被强制终止
- **THEN** ADTS 格式的流式特性使已写入的音频帧可直接播放
- **THEN** 恢复过程仅需截断尾部不完整帧

### Requirement: 音频中断处理与自动恢复
iPhoneRecordingViewModel SHALL 监听音频中断并支持自动恢复录音。

#### Scenario: 音频中断检测
- **WHEN** 收到 `AVAudioSession.interruptionNotification`（来电、Siri、其他 App 音频等）
- **THEN** MUST 判断中断类型（`.began` / `.ended`）
- **THEN** 中断开始时 MUST 立即停止录音并保存当前文件
- **THEN** MUST 保留会话状态（`sessionBaseFileName`、`sessionSegmentIndex`、`previousSegmentsDuration`）
- **THEN** MUST 设置 `showInterruptionWarning = true` 显示中断警告

#### Scenario: 自动恢复（autoResumeAfterInterruption = true）
- **WHEN** 音频中断发生且 `autoResumeAfterInterruption = true`
- **THEN** MUST 启动麦克风可用性检测定时器（每秒检查）
- **THEN** MUST 检查 `AVAudioSession.isOtherAudioPlaying` 和 `secondaryAudioShouldBeSilencedHint`
- **THEN** 麦克风持续空闲 5 秒后 MUST 尝试激活音频会话
- **THEN** 激活成功后 MUST 自动调用 `dismissWarningAndResume()`
- **THEN** `dismissWarningAndResume()` MUST 隐藏警告、递增 `sessionSegmentIndex`、调用 `startRecording()` 新建子录音

#### Scenario: 自动恢复失败重试
- **WHEN** 自动恢复时 `startRecording()` 失败
- **THEN** MUST 延迟 1 秒后重试
- **THEN** 重试超过 30 次后 MUST 发送本地通知提醒用户手动恢复
- **THEN** MUST 停止麦克风检测定时器

#### Scenario: iOS 中断结束回调
- **WHEN** 收到中断类型 `.ended` 且 options 包含 `.shouldResume`
- **THEN** 如果 `autoResumeAfterInterruption = true`，MUST 立即尝试恢复（无需等待 5 秒空闲检测）
- **THEN** 如果 `autoResumeAfterInterruption = false`，MUST 仅显示警告等待用户手动恢复

#### Scenario: 用户手动恢复
- **WHEN** 用户点击中断警告的"恢复"按钮
- **THEN** MUST 停止麦克风检测定时器
- **THEN** MUST 隐藏警告
- **THEN** MUST 递增 `sessionSegmentIndex` 并新建子录音

#### Scenario: 用户放弃恢复
- **WHEN** 用户点击中断警告的"停止"按钮
- **THEN** MUST 停止麦克风检测定时器
- **THEN** MUST 完全重置会话状态
- **THEN** MUST 对已保存的分段触发上传

### Requirement: 启动时孤儿文件修复
iPhoneRecordingViewModel SHALL 在 App 启动时自动检测并恢复强制中断产生的临时录音文件。

#### Scenario: 扫描临时文件
- **WHEN** App 启动后延迟 3 秒执行 `fixOrphanedRecordings()`
- **THEN** MUST 扫描 `audio/iphone/` 目录下所有以 `_` 开头的 `.aac` 文件
- **THEN** MUST 排除当前正在录音的临时文件
- **THEN** MUST 对每个孤儿文件调用 `ADTSVerificationService.recoverADTSFile()`

#### Scenario: ADTS 完整性校验与恢复
- **WHEN** 检测到孤儿 ADTS 文件
- **THEN** MUST 解析 ADTS 帧头（syncword 0xFFF），定位最后一个完整帧
- **THEN** 尾部不完整帧 MUST 截断
- **THEN** 恢复成功后 MUST 移除 `_` 前缀
- **THEN** MUST 通过 `AVURLAsset.load(.duration)` 读取恢复后音频文件的实际时长
- **THEN** MUST 读取已有的 session JSON（`{baseName}.json`），如不存在则从文件名解析 `sessionStartTime` 创建新 JSON
- **THEN** MUST 更新 JSON 中对应 segment 的 `duration`、`fileSize`、`status`（设为 `.completed`）
- **THEN** MUST 将更新后的 JSON 写入磁盘
- **THEN** JSON 更新完成后 MUST 入队上传，`recordedAt` 使用 JSON 中的 `sessionStartTime`

#### Scenario: 恢复失败处理
- **WHEN** ADTS 文件没有任何完整帧
- **THEN** MUST 删除该文件并记录错误日志

#### Scenario: 初始化完成标志
- **WHEN** `fixOrphanedRecordings()` 执行完毕
- **THEN** MUST 设置 `isInitialized = true`

### Requirement: 电量监控
iPhoneRecordingViewModel SHALL 在录音期间监控设备电量。

#### Scenario: 低电量警告
- **WHEN** 录音中检测到 `UIDevice.current.batteryLevel <= 0.15`
- **THEN** MUST 设置 `showLowBatteryWarning = true`
- **THEN** MUST NOT 自动停止录音

#### Scenario: 极低电量自动停止
- **WHEN** 录音中检测到 `UIDevice.current.batteryLevel <= 0.01`
- **THEN** MUST 立即停止录音并保存文件
- **THEN** MUST 将文件入队上传

### Requirement: iOS 后台录音
iPhoneRecordingViewModel SHALL 支持 App 进入后台后继续录音。

#### Scenario: 后台录音配置
- **WHEN** 录音开始
- **THEN** MUST 确保 Info.plist 已声明 `UIBackgroundModes: audio`（已存在）
- **THEN** MUST 配置 `AVAudioSession.Category.playAndRecord`
- **THEN** 音频会话保持活跃即可维持后台录音，无需额外的后台任务管理

#### Scenario: 后台录音无时间限制
- **WHEN** App 进入后台且录音进行中
- **THEN** iOS 后台音频模式 MUST 允许无限时长录音
- **THEN** 30 分钟自动切分仍然生效（控制单文件大小）

### Requirement: 会话元数据
iPhoneRecordingViewModel SHALL 为每个录音会话生成元数据 JSON。

#### Scenario: 元数据结构
- **WHEN** 录音会话开始
- **THEN** MUST 创建 `iPhoneRecordingSessionMetadata` JSON 文件
- **THEN** MUST 包含 `sessionId`（baseName）、`sessionStartTime`、`segments[]`、`source`
- **THEN** `source` 字段 MUST 为 `"recorded"`，用于在统一列表中区分录制和导入
- **THEN** 每个 segment MUST 包含 `segmentIndex`、`fileName`、`createdAt`、`duration`、`fileSize`、`status`

#### Scenario: 元数据更新
- **WHEN** 录音分段完成或停止
- **THEN** MUST 更新对应 segment 的 `duration`、`fileSize`、`status`（recording → completed / interrupted）

### Requirement: 文件存储目录
iPhoneRecordingViewModel SHALL 将录音文件存储在 iPhone 专属子目录。

#### Scenario: 存储路径
- **WHEN** 创建录音文件
- **THEN** MUST 存储在 `Documents/Hemory/users/<hash>/audio/iphone/` 目录
- **THEN** 临时文件和正式文件在同一目录（通过 `_` 前缀区分）
- **THEN** 元数据 JSON 与录音文件同目录

#### Scenario: 与导入文件共存
- **WHEN** `audio/iphone/` 目录已有导入文件
- **THEN** 录音文件 MUST 与导入文件共存
- **THEN** 通过文件名格式区分：录音文件为 `yyyyMMdd_HHmmss[_NN].aac`，导入文件为 `recording_yyyy-MM-dd_HH-mm-ss.m4a` 或 `import_*.m4a`

### Requirement: iPhone 每日日志系统
iPhoneLogger SHALL 提供按天存储的日志系统，支持删除后自动重建。

#### Scenario: 日志文件删除后重建
- **WHEN** 用户通过日志列表删除当天的日志文件
- **THEN** `deleteLog()` MUST 检测被删除的文件是否为当前缓存的日志文件
- **THEN** 如果是当前缓存文件，MUST 关闭 `cachedFileHandle` 并清除 `cachedDateString`
- **THEN** 下次写入日志时 MUST 自动创建新的日志文件并重建 file handle

#### Scenario: 网络请求日志拦截
- **WHEN** App 启动
- **THEN** MUST 通过 `NetworkLogInterceptor.register()` 注册 URLProtocol 拦截器
- **THEN** 所有 `URLSession.shared` 的请求 MUST 被自动拦截并写入 iPhoneLogger（category: "Network"）
- **THEN** 自定义 URLSession（如 `iPhoneVaultUploader`、`NetworkUploadService`）MUST 通过 `NetworkLogInterceptor.configuration()` 注入拦截器
- **THEN** 日志 MUST 记录请求方法、URL、body 大小、响应状态码、响应大小和耗时（毫秒）
- **THEN** 拦截器内部转发 MUST 使用独立的 URLSession（不带拦截器），避免无限递归
