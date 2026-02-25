## Context

iOS App 时间线视图（TimelineView / HomeView）当前展示 24 小时录音覆盖时段，并叠加 HealthKit 健康数据（心率、步数、睡眠）。数据加载采用 cache-first + 异步刷新模式，HealthKit 数据通过 actor 单例 `HealthKitService` 并行加载。

现有问题：
1. 时间线缺少日程上下文，用户无法直观关联"录音 ↔ 会议/活动"
2. 刷新操作依赖 header 中的黄色按钮，不符合 iOS 下拉刷新习惯
3. 离线提示嵌在 dateSummaryBar 中，不够醒目且与摘要数据混杂

已有基础设施：
- `HealthKitService` actor 模式（授权 → 查询 → 缓存）可直接复用于 EventKit
- `HealthLayerToggleView` 图层开关 UI 可扩展
- Info.plist 已声明 `NSCalendarsFullAccessUsageDescription`
- `int_calendar-link` spec 存在但为 TODO 状态（面向 CalDAV/ICS 导入，与本次 EventKit 本地读取不同）

## Goals / Non-Goals

**Goals:**
- 在时间线上叠加用户 iOS 原生日历事件，以蓝色线框区分于录音色块
- 提供日历源选择，用户可控制叠加哪些日历分类
- 用 `.refreshable` 下拉刷新替代 header 刷新按钮，统一刷新交互
- 离线提示独立为顶部 banner，与下拉刷新区域视觉协调

**Non-Goals:**
- 不做 CalDAV/ICS 外部日历导入（属于 `int_calendar-link` 的范畴）
- 不做日程事件的编辑/创建，仅只读叠加
- 不做日程与录音的自动关联匹配（后续功能）
- 不改变 Watch App 的任何行为

## Decisions

### 1. CalendarService 采用 actor 单例模式

与 `HealthKitService` 保持一致：`actor CalendarService` + `static let shared`。

理由：EventKit 的 `EKEventStore` 需要在同一实例上操作才能保持授权状态，actor 天然保证线程安全，且与现有 HealthKit 模式统一，降低认知负担。

替代方案：普通 class + @MainActor → 会限制在主线程，查询大量事件时可能卡 UI。

### 2. 日历分类选择存 UserDefaults

用 `calendar.selectedIDs: [String]` 存储用户选中的日历 identifier。

理由：日历选择是轻量偏好设置，不需要数据库；与健康图层开关的 UserDefaults 存储方式一致。

替代方案：存 CoreData → 过度设计，日历 ID 列表不超过几十个。

### 3. 日程叠加层级：录音块之上、健康数据之下

渲染顺序：hourGrid → Sleep → Segments → **Calendar** → StepCount → HeartRate → CurrentTime

理由：日程是"计划"层，录音是"实际"层，日程框在录音块之上可以让用户看到"这段录音覆盖了哪个日程"。健康数据（心率曲线、步数柱状）是最细粒度的叠加，放在最上层不遮挡日程框。

### 4. 蓝色线框 + 右上角标题的渲染方式

用 `RoundedRectangle.strokeBorder` 而非填充色块，与录音的实心色块形成视觉区分。标题放右上角避免与左侧时间列重叠。

理由：线框不遮挡底层录音色块，保持信息层次清晰。全天事件用窄条（固定 16pt 高度）显示在时间线顶部。

### 5. 下拉刷新用 SwiftUI 原生 `.refreshable`

直接在 ScrollView 上加 `.refreshable { await viewModel.refreshTimeline() }`。

理由：iOS 15+ 原生支持，自带 loading indicator 动画，零额外代码。HomeView 和 TimelineView 都用同一个 `refreshTimeline()` 方法，该方法已实现并行刷新时间线 + 健康数据，只需追加日历数据刷新。

替代方案：自定义下拉刷新组件 → 不必要的复杂度，原生方案已足够。

### 6. 离线 banner 独立于 ScrollView 内部顶部

从 dateSummaryBar 中移出离线文字，改为 ScrollView 内部第一个元素。下拉刷新时，banner 随内容一起下移，视觉上与刷新 indicator 自然衔接。

理由：放在 ScrollView 内部（而非外部固定位置）可以让下拉刷新的 indicator 出现在 banner 上方，形成"刷新 → 离线提示"的自然视觉流。刷新成功后 `isOffline = false`，banner 自动消失。

替代方案：固定在 header 下方 → 会占用固定空间，且与 `.refreshable` 的 indicator 位置冲突。

### 7. 日历数据与时间线/健康数据三路并行加载

在 `loadTimeline()` 中扩展为：
```swift
async let timelineTask = loadTimelineFromServer(generation: myGeneration)
async let healthTask = loadHealthData()
async let calendarTask = loadCalendarEvents()
_ = await (timelineTask, healthTask, calendarTask)
```

理由：日历查询是本地 EventKit 操作（毫秒级），不会成为瓶颈，但并行模式保持架构一致性。

## Risks / Trade-offs

**[EventKit 授权被拒] → 静默降级**
用户可能拒绝日历权限。CalendarService 返回空数组，日程开关自动隐藏，不影响其他功能。与 HealthKit 降级策略一致。

**[日历事件数量过多] → 缓存 + 仅查询非全天事件**
某些用户可能有大量日历事件。CalendarService 使用内存缓存（按日期 key），同一天不重复查询。全天事件单独处理为窄条，不参与时间轴位置计算。

**[移除刷新按钮的发现性] → 下拉刷新是 iOS 通用模式**
用户可能不知道可以下拉刷新。但这是 iOS 标准交互，且离线 banner 的存在会暗示"可以刷新"。风险较低。

**[日程线框与录音色块重叠时可读性] → 线框透明度 + 标题偏移**
当日程时间段与录音完全重叠时，线框叠在色块上。通过 `opacity(0.6)` 和标题放右上角来保持可读性。如果后续反馈不佳，可考虑给日程块加微弱背景色。
