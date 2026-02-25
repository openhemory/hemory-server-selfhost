## Context

当前 Watch App 录音完全依赖用户手动操作：打开 App → 点击开始 → 点击停止。对于每天固定时间录音的用户（如工作时间），重复操作成本高且容易遗忘。

现有架构基础：
- `RecordingViewModel` 管理录音生命周期（start/stop/autoSplit）
- `WatchSessionManager` + `WatchConnectivityService` 提供 Watch-iPhone 双向通信（`sendMessage` 实时 + `transferUserInfo` 离线队列）
- `UserConfigService` 已有配置同步模式（UserDefaults + Vault REST API）
- `AuraSettingsView` 使用 `@AppStorage` 管理 Watch 本地设置
- `ExtendedRuntimeManager` 管理后台录音会话（1 小时限制 + 30 分钟自动切分）

## Goals / Non-Goals

**Goals:**
- 用户在 iPhone 设置中配置录音调度规则（重复模式 + 时间段）
- 规则自动同步到 Watch，Watch 启动时加载、收到更新时立即生效
- Watch 在调度时间点可靠地自动开始/停止录音
- 自动停止前给用户 10 秒倒计时确认机会

**Non-Goals:**
- 不做自定义选择星期几（第一版只提供"每天"和"工作日"）
- 不做服务端调度推送（纯本地调度）
- 不修改录音内部机制（ExtendedRuntime、autoSplit 等保持不变）
- 不做 iPhone 端本机录音的调度（仅 Watch）

## Decisions

### Decision 1: 调度规则数据模型

```swift
struct RecordingSchedule: Codable {
    var enabled: Bool
    var repeatMode: RepeatMode          // .daily | .weekdays
    var timeSlot1: TimeSlot             // 必填
    var timeSlot2: TimeSlot?            // 选填
}

enum RepeatMode: String, Codable {
    case daily      // 每天
    case weekdays   // 周一至周五
}

struct TimeSlot: Codable {
    var startHour: Int      // 0-23
    var startMinute: Int    // 0-59
    var endHour: Int        // 0-23
    var endMinute: Int      // 0-59
}
```

**理由：** 简单的 JSON 结构，易于序列化传输和 UserDefaults 存储。不使用 iCal RRULE，避免过度设计。时间精度到分钟，24 小时制，覆盖绝大多数场景。

**校验规则：**
- 开始时间必须早于结束时间（不支持跨午夜）
- 两个时间段不能重叠
- 两个时间段之间至少间隔 1 分钟

### Decision 2: 三层触发机制

| 层级 | 机制 | 精确度 | 场景 |
|------|------|--------|------|
| 主要 | `UNUserNotificationCenter` 本地通知 | 秒级 | App 前台自动执行；后台通知用户点击唤醒 |
| 兜底 | `WKApplication.scheduleBackgroundRefresh` | 分钟级 | 在目标时间前 5 分钟调度，争取后台执行窗口补发通知 |
| 补充 | 前台 `Timer`（30 秒间隔） | 30 秒内 | App 已在前台时的持续检查 |

**理由：** WatchOS 不支持精确的后台定时唤醒。本地通知是最可靠的用户触达方式——App 在前台时通过 delegate 直接处理，不在前台时通知震动提醒用户。三层组合确保高覆盖率。

**通知调度策略：**
- 每次规则更新时，清除所有旧通知，重新注册未来 7 天的通知（WatchOS 限制最多 64 个 pending 通知）
- 每天 2 个时间段 × 2 个时间点（开始+结束）= 4 个通知/天，7 天 = 28 个通知，在限制内
- 通知 category 设为 `RECORDING_SCHEDULE`，带 `userInfo` 标记 action 类型（`start` / `stop`）

### Decision 3: 自动开始录音逻辑

- 检查当前是否在调度时段内 → 是 → 检查是否正在录音
- 已在录音 → 不打扰，不做任何操作
- 未在录音 → 检查"本时段手动停止"标记 → 无标记 → 调用 `RecordingViewModel.startRecording()`
- 有"本时段手动停止"标记 → 不自动开始（尊重用户意图）

**"本时段手动停止"标记：** 内存中的 `manualStopSlotId: String?`，值为时间段标识（如 `"slot1_2026-02-25"`）。当用户在调度时段内手动停止录音时设置，时段结束后清除。

**理由：** 避免用户手动停止后被反复自动开始的烦人体验。

### Decision 4: 自动停止录音 — 倒计时覆盖层

到达时段结束时间时：
1. 检查是否正在录音 → 否 → 不做任何事
2. 正在录音 → 弹出 `ScheduleStopOverlayView` 覆盖层
3. 显示"录音即将停止" + 10 秒倒计时环形进度
4. 大按钮"继续录音" → 取消停止，录音继续直到用户手动停止或下一个停止点
5. 小按钮"停止" → 立即执行 `stopRecording()`
6. 倒计时归零且无操作 → 自动执行 `stopRecording()`

**理由：** 默认停止是合理行为（用户设定了结束时间就是希望它停）。大按钮给"继续"是因为需要继续的场景更紧急（会议还没结束），应该更容易点到。

### Decision 5: 规则同步机制

**iPhone → Watch 方向：**
- 用户在 SettingsView 保存规则 → `UserConfigService` 序列化为 JSON → `WatchConnectivityService.syncScheduleToWatch()` 通过 `transferUserInfo` 发送
- 使用 `transferUserInfo` 而非 `sendMessage`，确保 Watch 不在线时也能排队送达

**Watch 端接收：**
- `WatchSessionManager` 在 `session(_:didReceiveUserInfo:)` 中识别 `recordingSchedule` key
- 反序列化后存入 `UserDefaults`（key: `recordingSchedule`）
- 通知 `RecordingScheduleService` 重新加载规则、重新注册通知

**Watch 启动时：**
- `RecordingScheduleService` 从 `UserDefaults` 加载规则
- 检查当前是否在调度时段内，是则触发自动开始逻辑
- 重新注册未来 7 天的本地通知

### Decision 6: Watch 设置界面只读显示

在 `AuraSettingsView` 的 Wi-Fi Only 开关下方，新增调度状态显示：
- 调度未启用 → 显示 "Schedule: Off"
- 调度已启用 → 显示 "Schedule: Weekdays 09:00-12:00, 13:00-18:00"（示例）
- 不提供编辑能力，引导文字 "Edit on iPhone"

**理由：** Watch 屏幕太小，时间选择器体验差。所有编辑在 iPhone 完成，Watch 只做状态确认。

## Risks / Trade-offs

- **[Risk] 通知权限** — 用户可能关闭通知权限，导致后台触发失效 → 首次启用调度时检查通知权限，未授权则引导用户开启
- **[Risk] 64 个通知上限** — 7 天 × 4 个/天 = 28 个，留有余量。但如果其他功能也用本地通知，需要统筹管理 → 当前 Watch App 无其他本地通知，暂不冲突
- **[Risk] Background Refresh 不可靠** — 系统可能不执行或大幅延迟 → 仅作为兜底，主要依赖本地通知
- **[Trade-off] 不支持跨午夜时段** — 简化实现，夜班用户暂不支持 → 第一版可接受，后续可扩展
- **[Trade-off] 不区分调度启动 vs 手动启动的录音** — 自动停止时不区分录音来源，只要在时段结束时正在录音就触发倒计时 → 简化逻辑，用户可通过"继续"按钮覆盖
