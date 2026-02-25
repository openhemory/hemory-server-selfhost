## Why

用户希望 Watch 能按工作时间自动开始和停止录音，无需每天手动操作。典型场景：工作日上午 9 点自动开始录音，下午 6 点自动停止，中间午休时段不录。

## What Changes

- iPhone 设置界面新增"录音调度"配置区域，用户可设置重复模式（每天/工作日）和最多两个时间段的开始/结束时间
- 调度规则通过 `WCSession.transferUserInfo` 同步到 Watch，Watch 本地持久化到 `UserDefaults`
- Watch 端新增调度执行服务，通过三层触发机制确保可靠性：
  1. **本地通知**（主要）：在开始/结束时间点触发，App 前台时自动执行，后台时通知用户点击唤醒
  2. **Background App Refresh**（兜底）：在目标时间前调度，争取后台执行窗口
  3. **前台定时器**（补充）：App 在前台时每 30 秒检查一次
- 自动开始：静默启动录音，已在录音则不打扰
- 自动停止：弹出 10 秒倒计时覆盖层，用户可选择"继续录音"或"停止"，无操作则自动停止
- Watch 设置界面显示当前调度状态（只读）

## Capabilities

### New Capabilities

- `local/iosapp/ui_recording-schedule`: iPhone 端录音调度设置界面 + 规则同步
- `local/watchapp/app_recording-schedule`: Watch 端调度执行服务 + 通知调度 + 倒计时停止 UI

### Modified Capabilities

- `local/watchapp/ui_aura`: AuraSettingsView 新增调度状态只读显示
- `local/iosapp/app_auth-lifecycle`: UserConfigService 扩展调度规则存储与同步

## Impact

- **iPhone**: `SettingsView.swift`（新增调度设置区域）、`UserConfigService.swift`（调度规则管理）、`WatchConnectivityService.swift`（推送规则到 Watch）
- **Watch**: 新增 `RecordingScheduleService.swift`（调度核心逻辑）、`ScheduleStopOverlayView.swift`（倒计时停止 UI）、修改 `RecordingViewModel.swift`（接入调度触发）、`WatchSessionManager.swift`（接收规则）、`AuraSettingsView.swift`（状态显示）
