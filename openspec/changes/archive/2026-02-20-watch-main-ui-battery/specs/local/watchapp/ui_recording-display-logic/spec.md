# Recording Display Logic - 录音时隐藏数字秒数

> spec.local.watchapp.ui_recording-display-logic (delta)

## ADDED Requirements

### Requirement: 录音时隐藏数字秒数显示
ClockFaceView MUST 在录音工作状态时隐藏数字秒数文本，仅保留时分针和模拟秒针。

#### Scenario: 录音时不显示数字秒数
- **WHEN** 用户正在录音且 ClockFaceView 的 isRecording 参数为 true
- **THEN** ClockFaceContent 不渲染数字秒数文本（HH:MM:SS 中的秒数部分）
- **AND** 保留数字时分显示和模拟秒针

#### Scenario: 非录音时显示完整时间
- **WHEN** 用户未录音且 ClockFaceView 的 isRecording 参数为 false
- **THEN** ClockFaceContent 显示完整数字时间（包括秒数）
- **AND** 所有指针正常显示

#### Scenario: 录音状态切换时平滑过渡
- **WHEN** 用户开始或停止录音导致 isRecording 状态变化
- **THEN** 数字秒数的显示/隐藏使用淡入淡出动画
- **AND** 过渡时长为 0.3 秒
