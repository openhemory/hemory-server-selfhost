## 1. 调度规则数据模型

- [ ] 1.1 新建 `RecordingSchedule.swift`（Watch App 和 iPhone 共享），定义 `RecordingSchedule`、`RepeatMode`、`TimeSlot` 结构体，遵循 `Codable`
- [ ] 1.2 实现校验方法：开始时间 < 结束时间、两时段不重叠、间隔 ≥ 1 分钟
- [ ] 1.3 实现 `isInActiveSlot(at: Date) -> (active: Bool, slotIndex: Int?)` 判断当前是否在时段内
- [ ] 1.4 实现 `shouldActivateToday(at: Date) -> Bool` 根据 repeatMode 判断今天是否生效

## 2. iPhone 设置界面 — 录音调度配置

- [ ] 2.1 在 `SettingsView.swift` 的"设备"section 下方新增"录音调度"section
- [ ] 2.2 新建 `RecordingScheduleSettingsView.swift`，包含：启用开关、重复模式选择（每天/工作日）、时间段 1（DatePicker 选开始和结束时间）、时间段 2（可选，展开/折叠）
- [ ] 2.3 保存时调用 `UserConfigService` 持久化 + 触发同步到 Watch

## 3. UserConfigService 扩展

- [ ] 3.1 新增 `recordingSchedule` 属性，UserDefaults key: `recordingSchedule`
- [ ] 3.2 新增 `saveSchedule(_ schedule: RecordingSchedule)` 方法：序列化存入 UserDefaults + 调用 `WatchConnectivityService.syncScheduleToWatch()`
- [ ] 3.3 新增 `loadSchedule() -> RecordingSchedule?` 方法

## 4. WatchConnectivityService 扩展（iPhone 端）

- [ ] 4.1 新增 `syncScheduleToWatch()` 方法：将 `RecordingSchedule` JSON 通过 `transferUserInfo` 发送，key 为 `recordingSchedule`
- [ ] 4.2 在现有 `syncTokensToWatch()` 流程中，附带同步调度规则（确保 Watch 绑定后也能收到）

## 5. WatchSessionManager 扩展（Watch 端）

- [ ] 5.1 在 `session(_:didReceiveUserInfo:)` 中识别 `recordingSchedule` key
- [ ] 5.2 反序列化后存入 `UserDefaults`（key: `recordingSchedule`）
- [ ] 5.3 发送 `NotificationCenter` 通知 `.recordingScheduleUpdated`

## 6. RecordingScheduleService（Watch 端核心）

- [ ] 6.1 新建 `RecordingScheduleService.swift`，单例模式
- [ ] 6.2 实现 `loadSchedule()` — 从 UserDefaults 加载规则
- [ ] 6.3 实现 `scheduleNotifications()` — 清除旧通知，注册未来 7 天的开始/结束本地通知（category: `RECORDING_SCHEDULE`，userInfo 标记 `start`/`stop`）
- [ ] 6.4 实现 `scheduleBackgroundRefresh()` — 在下一个触发时间前 5 分钟调度 `WKApplication.scheduleBackgroundRefresh`
- [ ] 6.5 实现前台定时器 — 30 秒间隔检查 `isInActiveSlot()`
- [ ] 6.6 实现 `handleScheduleTrigger(action:)` — 统一处理开始/停止触发
- [ ] 6.7 实现 `manualStopSlotId` 标记逻辑 — 用户手动停止时设置，时段结束后清除
- [ ] 6.8 监听 `.recordingScheduleUpdated` 通知，重新加载规则 + 重新注册通知

## 7. 本地通知处理（Watch 端）

- [ ] 7.1 在 `HemoryWatchApp` 或 `ExtensionDelegate` 中注册 `UNUserNotificationCenter.delegate`
- [ ] 7.2 实现 `userNotificationCenter(_:willPresent:)` — App 前台时拦截通知，调用 `RecordingScheduleService.handleScheduleTrigger()`
- [ ] 7.3 实现 `userNotificationCenter(_:didReceive:)` — 用户点击通知后，调用 `handleScheduleTrigger()`
- [ ] 7.4 首次启用调度时检查通知权限，未授权则请求授权

## 8. RecordingViewModel 接入

- [ ] 8.1 新增 `startScheduledRecording()` 方法 — 检查是否已在录音、是否有手动停止标记，满足条件后调用 `startRecording()`
- [ ] 8.2 新增 `requestScheduledStop()` 方法 — 设置 `showScheduleStopOverlay = true` 触发倒计时 UI
- [ ] 8.3 新增 `@Published showScheduleStopOverlay: Bool = false`
- [ ] 8.4 在手动 `stopRecording()` 中，检查是否在调度时段内，是则设置 `manualStopSlotId`

## 9. ScheduleStopOverlayView（Watch 端）

- [ ] 9.1 新建 `ScheduleStopOverlayView.swift`，显示"录音即将停止" + 10 秒环形倒计时
- [ ] 9.2 大按钮"继续录音" → 取消倒计时，关闭覆盖层
- [ ] 9.3 小按钮"停止" → 立即调用 `stopRecording()`，关闭覆盖层
- [ ] 9.4 倒计时归零 → 自动调用 `stopRecording()`，关闭覆盖层
- [ ] 9.5 在 `WatchMainView` 中通过 `.overlay` 条件显示

## 10. AuraSettingsView 调度状态显示

- [ ] 10.1 在 Wi-Fi Only 开关下方新增只读行，显示当前调度状态
- [ ] 10.2 未启用 → "Schedule: Off"；已启用 → 显示重复模式和时间段摘要
- [ ] 10.3 底部小字 "Edit on iPhone"

## 11. App 启动检查

- [ ] 11.1 在 Watch App 启动流程中调用 `RecordingScheduleService.loadSchedule()` + `scheduleNotifications()`
- [ ] 11.2 检查当前是否在调度时段内，是则触发 `startScheduledRecording()`
