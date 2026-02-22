## 1. 验证现有自动恢复流程

- [x] 1.1 验证 `handleAudioInterruption()` 中可恢复中断正确设置 `showInterruptionWarning = true`
- [x] 1.2 验证可恢复中断调用 `stopRecordingForInterruption()` 保存文件和会话状态
- [x] 1.3 验证可恢复中断调用 `startMicAvailabilityCheck()` 启动检测
- [x] 1.4 验证 `handleMicBecameAvailable()` 检查 `showInterruptionWarning` 并调用 `dismissWarningAndResume()`
- [x] 1.5 验证 `dismissWarningAndResume()` 正确调用 `startRecording()` 恢复录音

## 2. 修复自动恢复流程中的问题

- [x] 2.1 检查 `handleMicBecameAvailable()` 中的 guard 条件是否阻止了自动恢复
- [x] 2.2 确保 `dismissWarningAndResume()` 中 `shouldResume` 条件正确（`autoResumeAfterInterruption && interruptionType.canAutoResume`）
- [x] 2.3 确保 `dismissWarningAndResume()` 在调用 `startRecording()` 前正确设置 `wasInterrupted = true`
- [x] 2.4 确保弹窗自动关闭（`showInterruptionWarning = false`）在恢复流程中正确执行

## 3. 增加重试计数器和通知回退

- [x] 3.1 在 `RecordingViewModel` 中添加 `autoResumeRetryCount: Int` 属性
- [x] 3.2 在 `handleAudioInterruption()` 中重置 `autoResumeRetryCount = 0`
- [x] 3.3 修改 `startRecording()` 失败处理：每次重试时递增 `autoResumeRetryCount`
- [x] 3.4 在 `startRecording()` 中检查 `autoResumeRetryCount >= 30`，超过阈值调用 `NotificationHelper.sendResumeNotification()`
- [x] 3.5 确保通知发送后停止麦克风检测 timer（调用 `stopMicAvailabilityCheck()`）
- [x] 3.6 确保通知发送时保留会话状态（不调用 `resetRecordingState()`）

## 4. 修复通知发送逻辑

- [x] 4.1 检查 `NotificationHelper.sendResumeNotification()` 实现是否正确
- [x] 4.2 确保通知权限已请求（在 `HemoryWatchApp.setupNotifications()` 中）
- [x] 4.3 确保通知 category 和 action 已配置（`NotificationHelper.setupCategories()`）
- [x] 4.4 确保 `startRecording()` 中通知发送不受 `nsError.code == 560557684` 限制（所有错误类型都应触发通知回退）

## 5. 确保 ExtendedRuntimeSession 正常工作

- [x] 5.1 验证 `startMicAvailabilityCheck()` 中调用 `extendedRuntimeManager.startSession()`
- [x] 5.2 验证 `stopMicAvailabilityCheck()` 中调用 `extendedRuntimeManager.stopSession()`（仅在不录音时）

## 6. 保留用户可配置开关

- [x] 6.1 验证 `autoResumeAfterInterruption` UserDefaults 属性存在且默认为 true
- [x] 6.2 验证 `handleAudioInterruption()` 中检查该开关决定是否启动自动恢复
- [x] 6.3 确保开关关闭时仍显示弹窗等待用户手动恢复

## 7. 日志和代码清理

- [x] 7.1 添加日志记录自动恢复流程（中断发生、检测启动、自动点击恢复、恢复成功/失败）
- [x] 7.2 添加日志记录重试次数和通知发送事件
- [x] 7.3 添加代码注释说明自动恢复流程
- [x] 7.4 确保代码符合项目编码规范

## 8. 测试

- [ ] 8.1 测试 Siri 中断后自动恢复（弹窗显示后 5 秒自动恢复）
- [ ] 8.2 测试音乐播放中断后的行为（应持续重试，30 次后发送通知）
- [ ] 8.3 测试低电量中断（应显示弹窗，不自动恢复）
- [ ] 8.4 测试通知回退功能（模拟长期占用麦克风，验证通知发送和点击恢复）
- [ ] 8.5 测试用户关闭自动恢复开关后的行为（应显示弹窗等待手动点击）
