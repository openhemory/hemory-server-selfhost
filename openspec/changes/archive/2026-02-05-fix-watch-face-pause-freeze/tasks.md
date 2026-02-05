## 1. RecordingViewModel 优化

- [x] 1.1 将 `stopHoldTimer` 的间隔从 0.1 秒改为 0.2 秒

## 2. BreathingAuraView 动画优化

- [x] 2.1 移除 `AuraRingsView` 中的 `.animation(.easeInOut(duration: 0.1), value: stopProgress)`
- [x] 2.2 移除 `AuraGlowOverlay` 中的 `.animation(.easeInOut(duration: 0.1), value: stopProgress)`

## 3. 测试验证

- [x] 3.1 在 Watch 上测试长按停止录音，确认 UI 不再卡死
- [x] 3.2 确认时钟秒针在长按过程中正常走动
- [x] 3.3 确认进度动画仍然流畅显示
