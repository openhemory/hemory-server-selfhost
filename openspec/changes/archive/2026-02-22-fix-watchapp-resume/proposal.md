## Why

手表录音中断后存在两个问题：
1. 当前需要用户手动点击恢复按钮或通知才能继续录音，导致用户体验中断，且在后台场景下用户可能错过恢复时机，造成录音内容丢失
2. 当自动恢复彻底失败时，后台发送通知的功能失效了，用户无法收到通知来手动恢复

需要实现中断后的全自动恢复机制，同时修复通知回退功能作为最后保障。

## What Changes

- 保留中断警告弹窗，但麦克风可用后自动触发恢复按钮（等同于用户点击恢复）
- 增强后台自动恢复能力，确保 ExtendedRuntimeSession 保持活跃
- 自动恢复失败后持续重试，提高恢复成功率
- 修复通知回退功能：当自动恢复彻底失败时（如重试超过阈值），确保通知能正确发送
- 保留用户可配置的自动恢复开关（`autoResumeAfterInterruption`）

## Capabilities

### New Capabilities

无新增 capability，仅修改现有实现。

### Modified Capabilities

- `spec.local.watchapp.app.background-recording`: 修改中断恢复的触发机制，从"用户手动恢复"改为"系统自动点击恢复按钮"，包括：
  - 保留中断警告弹窗显示
  - 麦克风可用后自动调用 `dismissWarningAndResume()`（等同于用户点击恢复按钮）
  - 保持麦克风空闲检测时间 5 秒（已验证稳定）
  - 增加自动重试机制（失败后持续重试，提高成功率）
  - 修复通知回退功能：重试超过阈值后确保通知发送
  - 确保后台 ExtendedRuntimeSession 在检测期间保持活跃

## Impact

**受影响代码**：
- `app/Hemory Watch App/ViewModels/RecordingViewModel.swift`
  - `handleMicBecameAvailable()`: 自动调用 `dismissWarningAndResume()`（等同于用户点击恢复按钮）
  - `startRecording()`: 修复通知发送逻辑，确保重试失败后通知能正确触发
  - `checkMicAvailability()`: 增加重试计数，超过阈值后发送通知

- `app/Hemory Watch App/Views/BreathingAuraView.swift`
  - 保留 `SciFiWarningOverlay` 显示逻辑不变

- `app/Hemory Watch App/HemoryWatchApp.swift`
  - `NotificationHelper`: 确保通知权限和发送逻辑正常工作

**不影响**：
- 录音文件格式和存储逻辑
- 上传队列和 Vault 集成
- 用户手动停止录音的流程
- 低电量、存储满等不可恢复中断的处理

**依赖**：
- 无新增外部依赖
- 依赖现有的 `ExtendedRuntimeManager` 和 `AVAudioSession` API
