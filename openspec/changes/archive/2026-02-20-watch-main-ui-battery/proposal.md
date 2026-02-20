## Why

当前主界面顶部的呼吸灯动画已不再需要，且缺少电池续航时间的直观显示。用户需要清晰了解手表还能录音多久，以便合理安排使用。同时，录音时显示数字秒针会增加视觉干扰，影响专注体验。

## What Changes

- **Remove breathing aura from top center**: 删除 BreathingAuraView 中顶部中间的 AuraStatusDot 呼吸灯组件及相关动画代码
- **Add battery capacity bar at top center**: 在顶部中间位置新增电池容量条，按小时刻度显示剩余可录音时长，动态计算每小时电量消耗并更新显示
- **Hide digital second hand when recording**: ClockFaceView 在录音工作状态时不显示数字秒针（保留时分针和模拟秒针）

## Capabilities

### New Capabilities
- `local/watchapp/ui_battery-indicator`: 电池容量条 UI 组件，显示按小时刻度的剩余录音时长，包含电量消耗计算逻辑

### Modified Capabilities
- `local/watchapp/ui_aura`: 移除顶部呼吸灯，集成电池容量条组件
- `local/watchapp/ui_recording-display-logic`: 录音时隐藏数字秒针显示

## Impact

**Affected Code:**
- `app/Hemory Watch App/Views/BreathingAuraView.swift`: 删除 AuraStatusDot 组件及其调用
- `app/Hemory Watch App/Views/ClockFaceView.swift`: 修改 ClockFaceContent，录音时不显示数字秒数文本
- 新增电池容量条组件文件（待设计确定）

**User Experience:**
- 顶部视觉更简洁，电池信息更实用
- 录音时表盘更专注，减少数字秒针的视觉干扰
