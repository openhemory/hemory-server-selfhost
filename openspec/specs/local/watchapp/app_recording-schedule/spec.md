# spec.local.watchapp.app_recording-schedule

## Overview

Watch 端录音调度执行服务，根据 iPhone 同步过来的调度规则，在指定时间自动开始和停止录音。

## Schedule Receiving

- `WatchSessionManager` 在 `session(_:didReceiveUserInfo:)` 中识别 `recordingSchedule` key
- 反序列化 `RecordingSchedule` 存入 `UserDefaults`（key: `recordingSchedule`）
- 发送 `Notification.Name.recordingScheduleUpdated` 通知

## RecordingScheduleService

单例服务，职责：

### 规则管理
- `loadSchedule()` — 从 UserDefaults 加载 `RecordingSchedule`
- 监听 `.recordingScheduleUpdated`，收到后重新加载规则 + 重新注册通知
- App 启动时调用 `loadSchedule()` + 检查当前是否在时段内

### 三层触发机制

**1. 本地通知（主要）**

`scheduleNotifications()`:
- 清除所有 category 为 `RECORDING_SCHEDULE` 的 pending 通知
- 注册未来 7 天的开始/结束时间点通知
- 每个通知 userInfo 包含 `action: "start"/"stop"` 和 `slotIndex: 0/1`
- 7 天 × 最多 4 个/天 = 最多 28 个，在 watchOS 64 个上限内

通知处理：
- App 前台：`userNotificationCenter(_:willPresent:)` 拦截，直接调用 `handleScheduleTrigger(action:)`，不显示 banner
- 用户点击通知或操作按钮：`userNotificationCenter(_:didReceive:)` 直接发送 `.scheduledRecordingStart` / `.scheduledRecordingStop` 通知，绕过 `handleScheduleTrigger` 的防重和时段检查。用户点击是明确意图，不应被自动调度的 `hasFiredStartThisSession` 或 `isInActiveSlot` 拦截
- 用户划掉通知（dismiss）：不触发任何操作

**2. Background App Refresh（兜底）**

- 在下一个触发时间前 5 分钟调度 `WKApplication.scheduleBackgroundRefresh`
- `HemoryWatchApp` 通过 `.backgroundTask(.appRefresh("recordingScheduleRefresh"))` 注册后台任务处理入口
- 回调中调用 `RecordingScheduleService.handleBackgroundRefresh()`：加载规则、检查时段、触发录音、重新注册通知和下一次后台刷新

**3. 前台定时器（补充）**

- App 在前台时启动 30 秒间隔 `Timer`
- 每次 tick 调用 `checkSchedule()` 判断是否在活跃时段

### 触发逻辑

`handleScheduleTrigger(action:)`:

**action == "start":**
1. 检查 `schedule.enabled` → false 则忽略
2. 检查 `shouldActivateToday()` → false 则忽略
3. 检查 `isInActiveSlot()` → false 则忽略
4. 检查 RecordingViewModel 是否正在录音 → 是则不打扰
5. 检查 `manualStopSlotId` 是否匹配当前时段 → 匹配则不自动开始
6. 调用 `RecordingViewModel.startScheduledRecording()`

**action == "stop":**
1. 检查是否正在录音 → 否则忽略
2. 调用 `RecordingViewModel.requestScheduledStop()` → 触发倒计时覆盖层

### 手动停止标记

- `manualStopSlotId: String?` — 内存属性
- 格式：`"slot{index}_{yyyy-MM-dd}"`，如 `"slot0_2026-02-25"`
- 用户在调度时段内手动停止录音时设置
- 时段结束后清除（在 stop action 处理中清除）

## ScheduleStopOverlayView

倒计时停止确认覆盖层：

- 显示"录音即将停止" + 10 秒环形倒计时动画
- 全程震动提醒：开始时 `.notification` 强震引起注意，10~4 秒每秒 `.directionUp` 轻震，3~1 秒每秒 `.directionDown` 加重紧迫感，0 秒 `.stop` 收尾确认
- 大按钮"继续录音" → 取消倒计时，关闭覆盖层，录音继续
- 小按钮"停止" → 立即 `stopRecording()`，关闭覆盖层
- 倒计时归零无操作 → 自动 `stopRecording()`，关闭覆盖层
- 通过 `WatchMainView` 的 `.overlay` modifier 条件显示，由 `RecordingViewModel.showScheduleStopOverlay` 控制

## RecordingViewModel 扩展

- `startScheduledRecording()` — 调度触发的录音启动入口
- `requestScheduledStop()` — 设置 `showScheduleStopOverlay = true`
- `@Published showScheduleStopOverlay: Bool = false`
- 手动 `stopRecording()` 中检查是否在调度时段内，是则通知 `RecordingScheduleService` 设置 `manualStopSlotId`

## AuraSettingsView 扩展

在 Wi-Fi Only 开关下方新增只读行：
- 未启用 → "Schedule: Off"
- 已启用 → 显示摘要，如 "Weekdays 09:00-12:00, 13:00-18:00"
- 底部小字 "Edit on iPhone"

## Notification Permission

首次启用调度时（Watch 端收到 enabled=true 的规则）：
- 检查 `UNUserNotificationCenter.getNotificationSettings()`
- 未授权 → 请求 `requestAuthorization(options: [.alert, .sound])`
- 被拒绝 → 日志记录，调度仍生效但仅依赖前台定时器和 Background Refresh

## Files

- `RecordingScheduleService.swift` — 调度核心服务（新建）
- `ScheduleStopOverlayView.swift` — 倒计时停止 UI（新建）
- `RecordingViewModel.swift` — 新增调度相关方法和属性
- `WatchSessionManager.swift` — 新增调度规则接收
- `AuraSettingsView.swift` — 新增调度状态只读显示
- `WatchMainView.swift` — 新增覆盖层条件显示
- `HemoryWatchApp.swift` — 注册通知 delegate + 启动检查
