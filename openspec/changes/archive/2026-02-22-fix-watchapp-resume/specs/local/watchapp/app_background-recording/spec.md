# spec.local.watchapp.app.background-recording

> Delta spec: 中断后自动恢复机制

## MODIFIED Requirements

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

#### Scenario: 用户手动恢复（通知点击）
- **WHEN** 用户点击通知恢复录音
- **THEN** MUST 取消已发送的通知
- **THEN** MUST 递增 sessionSegmentIndex
- **THEN** MUST 新建子录音文件继续录制
- **THEN** MUST 重置 wasInterrupted 标志
