# spec.local.iosapp.ui_recording-schedule

## Overview

iPhone 端录音调度设置界面，允许用户配置 Watch 自动录音的时间规则。

## Data Model

```swift
struct RecordingSchedule: Codable {
    var enabled: Bool
    var repeatMode: RepeatMode
    var timeSlot1: TimeSlot
    var timeSlot2: TimeSlot?
}

enum RepeatMode: String, Codable {
    case daily
    case weekdays
}

struct TimeSlot: Codable {
    var startHour: Int      // 0-23
    var startMinute: Int    // 0-59
    var endHour: Int        // 0-59
    var endMinute: Int      // 0-59
}
```

校验规则：
- 开始时间 < 结束时间（不支持跨午夜）
- 两个时间段不能重叠，间隔 ≥ 1 分钟

## UI Structure

入口：`SettingsView` → "设备" section 下方新增"录音调度" section → 导航到 `RecordingScheduleSettingsView`

`RecordingScheduleSettingsView` 布局：
1. 启用开关（Toggle）
2. 重复模式（Picker：每天 / 工作日）
3. 时间段 1（必填）：开始时间 DatePicker + 结束时间 DatePicker
4. 时间段 2（选填）：展开/折叠按钮，展开后同上
5. 保存按钮

## Storage & Sync

- 保存到 `UserDefaults`（key: `recordingSchedule`），通过 `UserConfigService.saveSchedule()` 
- 保存时自动调用 `WatchConnectivityService.syncScheduleToWatch()`，通过 `WCSession.transferUserInfo` 推送到 Watch
- 在 `syncTokensToWatch()` 流程中附带同步调度规则，确保 Watch 绑定后也能收到
- `enabled=false` 时绕过时段校验（`isValid`），直接保存并同步，确保用户关闭调度后 Watch 立即停止自动录音
- `WatchConnectivityService` 新增 `pendingScheduleSync` 属性：Watch 未激活/未连接时暂存调度数据，在 `activationDidComplete` 和 `sessionWatchStateDidChange` 中统一重试，与 `pendingTokenSync` 机制对齐

## Files

- `RecordingSchedule.swift` — 共享数据模型（iPhone + Watch 共用）
- `RecordingScheduleSettingsView.swift` — 设置界面
- `SettingsView.swift` — 新增导航入口
- `UserConfigService.swift` — 新增 schedule 存储方法
- `WatchConnectivityService.swift` — 新增 `syncScheduleToWatch()`
