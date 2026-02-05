## Context

用户在录音过程中点击表盘想要暂停/停止录音时，界面出现卡死现象。

**当前实现分析**：

1. `BreathingAuraView` 使用 `DragGesture(minimumDistance: 0)` 来检测按压：
   - `onChanged` 触发 `handlePressStart()` - 开始长按计时器
   - `onEnded` 触发 `handlePressEnd()` - 取消长按或执行操作

2. `RecordingViewModel` 中的长按计时器：
   - `startLongPressTimer()` 创建 0.1 秒间隔的 Timer，每次更新 `stopProgress`
   - `stopProgress` 是 `@Published` 属性，每 0.1 秒触发 UI 更新

3. **问题根源**：
   - `TimelineView(.periodic(from: .now, by: 1.0))` 在 `ClockFaceView` 中每秒刷新时钟
   - 长按时 `stopProgress` 每 0.1 秒更新，触发多个 `.animation()` 修饰符
   - `AuraGlowOverlay` 和 `AuraRingsView` 都监听 `stopProgress`，并有 `.animation(.easeInOut(duration: 0.1), value: stopProgress)`
   - 多个动画同时运行 + TimelineView 刷新 = UI 线程过载

4. **额外问题**：
   - `DragGesture` 的 `onChanged` 会被连续调用，虽然有 `guard pressStartTime == nil` 保护，但仍有开销
   - `hideHintTask` 使用 `Task.sleep`，可能与主线程 Timer 产生竞争

## Goals / Non-Goals

**Goals:**
- 修复点击表盘时的 UI 卡死问题
- 保持现有的长按 2 秒停止录音功能
- 保持时钟显示的流畅性

**Non-Goals:**
- 不改变用户交互逻辑（仍然是长按停止）
- 不重构整个录音界面

## Decisions

### 决策 1: 降低 stopProgress 更新频率

**选择**: 将 Timer 间隔从 0.1 秒改为 0.2 秒

**理由**: 
- 0.1 秒更新一次 = 每秒 10 次 UI 刷新，对 Watch 来说太频繁
- 0.2 秒仍能提供流畅的进度动画，但减少 50% 的 UI 更新

**备选方案**:
- 使用 `CADisplayLink` - 但 watchOS 支持有限
- 完全移除进度动画 - 用户体验下降

### 决策 2: 移除 stopProgress 相关的隐式动画

**选择**: 移除 `.animation(.easeInOut(duration: 0.1), value: stopProgress)`

**理由**:
- 每次 `stopProgress` 变化都触发动画计算
- 动画叠加导致 UI 线程阻塞
- 进度条本身的变化已经足够平滑，不需要额外动画

### 决策 3: 优化 DragGesture 处理

**选择**: 在 `handlePressStart()` 中添加更早的 return 检查

**理由**:
- 减少不必要的状态检查和日志输出
- `DragGesture.onChanged` 可能被高频调用

## Risks / Trade-offs

| 风险 | 缓解措施 |
|------|----------|
| 降低更新频率可能让进度动画看起来不够流畅 | 0.2 秒间隔仍然足够流畅，用户难以察觉差异 |
| 移除动画可能让 UI 变化显得生硬 | 进度条的渐变本身已提供视觉过渡 |
| 修改可能引入新的 bug | 改动范围小，只涉及 Timer 间隔和动画修饰符 |

## 实现要点

1. **RecordingViewModel.swift**:
   ```swift
   // 将 Timer 间隔从 0.1 改为 0.2
   stopHoldTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true)
   ```

2. **BreathingAuraView.swift**:
   ```swift
   // 移除这些行:
   // .animation(.easeInOut(duration: 0.1), value: stopProgress)
   ```

3. **AuraRingsView** 和 **AuraGlowOverlay**:
   - 同样移除 `.animation(.easeInOut(duration: 0.1), value: stopProgress)`
