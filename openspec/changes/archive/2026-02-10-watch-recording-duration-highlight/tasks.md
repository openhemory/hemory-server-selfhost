## 1. 修改 BreathingAuraView 显示逻辑

- [x] 1.1 修改底部区域条件判断：录音中（isActive）始终显示时长，替代仅在 showStopHint 或 isPreparingToStop 时显示
- [x] 1.2 调整 showStopHint 的作用：仅控制 "Hold 2s to stop" 提示文字的显示，不再控制时长的显示/隐藏
- [x] 1.3 保留 hideHintTask 延迟逻辑：用于在短按后延迟隐藏 "Hold 2s to stop" 提示，但时长保持可见

## 2. 测试验证

- [x] 2.1 验证单分段录音时，时长始终显示在底部
- [x] 2.2 验证多分段录音时，总时长和分段信息正确显示
- [x] 2.3 验证长按停止时，时长和 "Hold 2s to stop" 同时显示
- [x] 2.4 验证短按后，"Hold 2s to stop" 延迟隐藏，但时长保持可见
- [x] 2.5 验证停止录音后，底部恢复显示 "HEMORY"
