## Why

点击表盘暂停录音时出现卡死现象。问题出在 `BreathingAuraView.swift` 中的手势处理逻辑：`DragGesture(minimumDistance: 0)` 与长按计时器 (`startLongPressTimer`) 的交互可能导致 UI 线程阻塞或状态不一致。

## What Changes

- 修复 `BreathingAuraView` 中的手势处理逻辑，避免 UI 卡死
- 优化 `handlePressStart()` 和 `handlePressEnd()` 的状态管理
- 确保长按计时器 (`stopHoldTimer`) 在主线程正确调度和取消
- 可能需要将 `DragGesture` 替换为更合适的手势识别器（如 `LongPressGesture` 或 `TapGesture` 组合）

## Capabilities

### New Capabilities
<!-- 无新功能 -->

### Modified Capabilities
<!-- 修复现有录音控制交互的 bug，不涉及 spec 级别的需求变更 -->

## Impact

- **受影响代码**: 
  - `app/Hemory Watch App/Views/BreathingAuraView.swift` - 手势处理逻辑
  - `app/Hemory Watch App/ViewModels/RecordingViewModel.swift` - 长按计时器相关方法 (`startLongPressTimer`, `cancelLongPress`, `completeLongPress`)
- **用户体验**: 修复后用户可以正常点击表盘暂停/停止录音，不再出现卡死
