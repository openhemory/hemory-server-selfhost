# spec.local.watchapp.app.background-recording

> 后台录音：ExtendedRuntimeSession、30 分钟自动切分、ADTS 格式、强制中断恢复

## Requirements

### Requirement: 30 分钟自动分段录音
Watch App MUST 每 30 分钟自动切分录音，生成独立的子录音文件。

#### Scenario: 30 分钟无缝切分
- **WHEN** 录音持续时间达到 30 分钟（1800 秒）
- **THEN** MUST 执行无缝切分（seamlessSplitRecording）
- **THEN** MUST 先创建新 AVAudioRecorder 并调用 record() 开始录音
- **THEN** MUST 确认新 recorder 成功录音后，再停止旧 AVAudioRecorder
- **THEN** MUST NOT 在切分过程中 deactivate 或重新 activate 音频会话（音频会话始终保持 active）
- **THEN** MUST 在停止旧 recorder 前将 audioRecorder 引用指向新 recorder（确保 delegate 回调正确路由）
- **THEN** MUST 将旧 recorder 的已完成文件加入上传队列（使用切分前捕获的旧 segment 参数）
- **THEN** 用户感知不到切分中断

#### Scenario: 无缝切分时 delegate 回调处理
- **WHEN** 旧 recorder 被停止后触发 audioRecorderDidFinishRecording delegate
- **GIVEN** audioRecorder 已指向新 recorder
- **THEN** MUST 通过 `recorder !== audioRecorder` 检查识别为旧 recorder 的回调
- **THEN** MUST 忽略旧 recorder 的回调，不执行 finalizeRecording
- **THEN** MUST NOT 清除 audioRecorder 引用（已指向新 recorder）

#### Scenario: 无缝切分失败时降级为 legacy 切分
- **WHEN** 无缝切分中新 AVAudioRecorder 创建或 record() 失败
- **THEN** MUST 回滚 sessionSegmentIndex
- **THEN** MUST 降级为 legacySplitRecording（停止旧 recorder 后立即调用 startRecording）
- **THEN** legacySplitRecording MUST 不等待 delegate 回调，立即尝试重启录音

#### Scenario: 无缝切分参数捕获
- **WHEN** 执行无缝切分
- **THEN** MUST 在覆盖实例变量前捕获旧 segment 的所有参数（recordingID、startTime、elapsed、segmentIndex）
- **THEN** MUST 将捕获的旧参数传递给 enqueueCompletedSegment，避免读到已被新 segment 覆盖的值

#### Scenario: 文件命名规则
- **WHEN** 新录音会话开始
- **THEN** 主文件命名为 `yyyyMMdd_HHmmss.aac`（不带后缀）
- **THEN** 后续子录音命名为 `yyyyMMdd_HHmmss_01.aac`、`yyyyMMdd_HHmmss_02.aac`，依次递增

#### Scenario: 累计时长显示
- **WHEN** 录音进行中发生自动切分
- **THEN** UI 显示的录音时长 MUST 为所有分段的累计时长（`previousSegmentsDuration + elapsedSeconds`）
- **THEN** MUST NOT 在切分时重置显示时长

### Requirement: 异常中断时立即保存
所有异常中断 MUST 立即保存当前录音文件。

#### Scenario: 音频中断时保存
- **WHEN** 录音因音频中断（Siri、电话、闹钟等）被打断
- **THEN** MUST 立即停止录音并保存当前文件
- **THEN** MUST 将文件加入上传队列
- **THEN** MUST 保留会话状态（sessionBaseFileName、sessionSegmentIndex）

#### Scenario: 低电量时保存
- **WHEN** 电池电量降至临界值（≤ 1%）
- **THEN** MUST 立即停止录音并保存当前文件
- **THEN** MUST 将文件加入上传队列

#### Scenario: ExtendedRuntimeSession 过期时无缝切分
- **WHEN** ExtendedRuntimeSession 即将过期（onSessionWillExpire，剩余 ~30 秒）
- **THEN** MUST 先调用 startSession(force: true) 强制创建新 session（在旧 session 过期前续期后台执行权限）
- **THEN** MUST 再执行无缝切分（seamlessSplitRecording）
- **THEN** MUST NOT 等旧 session 过期后再创建新 session（后台执行权限会丢失）

### Requirement: 中断恢复时新建子录音
异常中断恢复后 MUST 自动新建下一个子录音继续录制，通过自动触发恢复按钮实现（无需用户手动点击）。

#### Scenario: 音频中断后显示弹窗并启动检测
- **WHEN** 音频中断发生（Siri、电话、闹钟等）
- **THEN** MUST 立即停止录音并保存当前文件
- **THEN** MUST 保留会话状态（sessionBaseFileName、sessionSegmentIndex）
- **THEN** MUST 显示中断警告弹窗（showInterruptionWarning = true）
- **THEN** MUST 启动麦克风可用性检测（micCheckTimer）
- **THEN** MUST 保持 ExtendedRuntimeSession 活跃，确保后台检测正常工作

#### Scenario: 麦克风可用性检测
- **WHEN** 麦克风检测 timer 运行中
- **THEN** MUST 每秒检查麦克风是否被其他音频占用（isOtherAudioPlaying）
- **THEN** MUST 检查音频会话是否应该静音（secondaryAudioShouldBeSilencedHint）
- **THEN** 如果麦克风被占用，MUST 重置空闲计时器
- **THEN** 如果麦克风持续空闲 5 秒，MUST 尝试激活音频会话确认可用性

#### Scenario: 麦克风可用后自动触发恢复按钮
- **WHEN** 麦克风持续空闲 5 秒且音频会话激活成功
- **THEN** MUST 检查 showInterruptionWarning 为 true
- **THEN** MUST 自动调用 dismissWarningAndResume()（等同于用户点击恢复按钮）
- **THEN** dismissWarningAndResume() MUST 停止麦克风检测 timer
- **THEN** dismissWarningAndResume() MUST 隐藏弹窗（showInterruptionWarning = false）
- **THEN** dismissWarningAndResume() MUST 递增 sessionSegmentIndex
- **THEN** dismissWarningAndResume() MUST 调用 startRecording() 新建子录音
- **THEN** MUST 累加 previousSegmentsDuration

#### Scenario: 自动恢复失败后重试
- **WHEN** startRecording() 因音频会话激活失败（错误码 560557684）
- **THEN** MUST 延迟 1 秒后自动重试
- **THEN** MUST 保留会话状态（sessionBaseFileName、sessionSegmentIndex）
- **THEN** MUST 记录重试次数
- **THEN** 如果重试次数超过阈值（30 次），MUST 发送通知提醒用户手动恢复
- **THEN** 如果重试次数未超过阈值，MUST 继续重试

#### Scenario: 通知回退机制
- **WHEN** 自动恢复重试超过 30 次仍失败
- **THEN** MUST 调用 NotificationHelper.sendResumeNotification()
- **THEN** 通知标题 MUST 为 "Recording Interrupted"
- **THEN** 通知内容 MUST 为 "Tap to resume recording"
- **THEN** MUST 保留会话状态，用户点击通知后仍可作为子录音恢复
- **THEN** MUST 停止麦克风检测 timer

#### Scenario: 用户可配置的自动恢复开关
- **WHEN** 用户在设置中关闭自动恢复开关（autoResumeAfterInterruption = false）
- **THEN** 音频中断发生时 MUST NOT 启动麦克风检测
- **THEN** MUST 显示中断警告弹窗，等待用户手动点击恢复
- **THEN** 用户点击恢复后，MUST 递增 sessionSegmentIndex 并新建子录音

#### Scenario: 不可恢复中断仍显示警告
- **WHEN** 发生不可恢复的中断（低电量 ≤ 1%、存储满）
- **THEN** MUST 显示中断警告弹窗
- **THEN** MUST NOT 启动自动恢复流程
- **THEN** MUST 完全停止录音并重置会话状态

#### Scenario: ExtendedRuntimeSession 保持活跃
- **WHEN** 麦克风检测 timer 启动时
- **THEN** MUST 调用 extendedRuntimeManager.startSession()
- **THEN** MUST 保持 ExtendedRuntimeSession 运行，确保后台 Timer 正常工作
- **WHEN** 麦克风检测停止且不在录音中
- **THEN** MUST 调用 extendedRuntimeManager.stopSession()

#### Scenario: ExtendedRuntimeSession 强制续期
- **WHEN** 调用 startSession(force: true) 强制续期
- **THEN** MUST 无条件 invalidate 旧 session 并创建新 session（即使旧 session 仍在 running 状态）
- **THEN** 新 session 的 didStart delegate MUST 通过 `===` 检查只处理当前 session 的回调
- **THEN** 旧 session 的 didInvalidateWith delegate MUST 通过 `===` 检查忽略，不清理新 session 的状态
- **THEN** 旧 session 的 onSessionDidEnd 回调 MUST NOT 触发（避免误判为意外结束并重试）

#### Scenario: 用户手动恢复（通知点击）
- **WHEN** 用户点击通知恢复录音
- **THEN** MUST 取消已发送的通知
- **THEN** MUST 递增 sessionSegmentIndex
- **THEN** MUST 新建子录音文件继续录制
- **THEN** MUST 重置 wasInterrupted 标志

### Requirement: ADTS 格式录音
Watch App MUST 使用 ADTS (Audio Data Transport Stream) 格式录音，确保强制中断后可恢复。

#### Scenario: 录音格式配置
- **WHEN** 创建 AVAudioRecorder 实例
- **THEN** MUST 设置 `AVFormatIDKey: kAudioFormatMPEG4AAC`
- **THEN** MUST 设置 `AVAudioFileTypeKey: kAudioFileAAC_ADTSType`（ADTS 封装）
- **THEN** MUST 使用 `.aac` 文件扩展名
- **THEN** 编码参数：AAC-LC, 16kHz, mono, 48kbps

#### Scenario: ADTS 格式优势
- **WHEN** 录音过程中 App 被强制终止（force-kill、系统杀死、设备关机）
- **THEN** ADTS 格式的流式特性使得已写入的音频帧可直接播放
- **THEN** 无需复杂的容器修复（moov atom 重建）
- **THEN** 恢复过程仅需截断尾部不完整帧，无二次转码

### Requirement: 强制中断后文件恢复
Watch App MUST 在启动时自动检测并恢复强制中断产生的临时录音文件。

#### Scenario: 检测临时文件
- **WHEN** App 启动时
- **THEN** MUST 扫描录音目录下所有以 `_` 开头的 `.aac` 文件（临时文件标记）
- **THEN** MUST 排除当前正在录音的临时文件（与 pendingFileName 匹配的文件），避免误删活跃录音
- **THEN** MUST 对每个临时文件执行 ADTS 完整性校验

#### Scenario: ADTS 完整性校验与截断恢复
- **WHEN** 检测到临时 ADTS 文件
- **THEN** MUST 调用 ADTSVerificationService.recoverADTSFile()
- **THEN** MUST 解析 ADTS 帧头（syncword 0xFFF），定位最后一个完整帧的结束位置
- **THEN** 如果文件尾部存在不完整帧，MUST 截断到最后完整帧位置
- **THEN** MUST 保留所有完整帧的原始比特流，不做任何转码
- **THEN** 恢复成功后将文件移动到正式目录（移除 `_` 前缀）

#### Scenario: 恢复失败处理
- **WHEN** ADTS 文件没有任何完整帧（完全损坏）
- **THEN** MUST 删除该文件并记录错误日志
- **THEN** MUST NOT 尝试转码或其他修复手段

#### Scenario: 历史 M4A 文件兼容
- **WHEN** 检测到临时 `.m4a` 文件（历史遗留）
- **THEN** MUST 使用 M4ARepairService 尝试修复（保留向后兼容）
- **THEN** 新录音 MUST 使用 ADTS 格式，不再产生 M4A 临时文件

### Requirement: 录音停止时避免 UI 阻塞
录音停止流程 MUST 避免在主线程执行耗时操作，确保 UI 立即响应。

#### Scenario: 立即重置录音状态
- **WHEN** 用户停止录音（长按 2 秒或自动切分）
- **THEN** MUST 在获取文件大小后立即调用 resetRecordingState()
- **THEN** MUST 在主线程上立即清除 isRecording、elapsedSeconds 等状态
- **THEN** UI MUST 在 100ms 内恢复响应

#### Scenario: 后台计算 CRC32 校验和
- **WHEN** 录音文件需要计算 CRC32 校验和
- **THEN** MUST 在后台线程（Task.detached）中执行 CRC32.calculate()
- **THEN** MUST NOT 在主线程同步读取整个文件
- **THEN** 计算完成后通过 MainActor.run 回主线程更新 RecordingManager

#### Scenario: 后台入队上传任务
- **WHEN** 录音文件需要加入 Vault 上传队列
- **THEN** MUST 在后台线程中调用 VaultUploader.enqueueUpload()
- **THEN** MUST NOT 阻塞主线程等待入队完成
- **THEN** 录音注册完成后通过 MainActor.run 更新 UI
