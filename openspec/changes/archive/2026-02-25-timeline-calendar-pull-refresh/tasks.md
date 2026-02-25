## 1. 数据层：CalendarEvent 实体 + CalendarService

- [x] 1.1 新建 `app/Hemory/Domain/Entities/CalendarEvent.swift`，定义 CalendarEvent struct（id, title, startDate, endDate, calendarTitle, isAllDay）
- [x] 1.2 新建 `app/Hemory/Data/Services/CalendarService.swift`，实现 actor 单例：EKEventStore 持有、requestAuthorization、isAuthorized 属性
- [x] 1.3 实现 `loadEvents(for:forceRefresh:)` — EventKit 查询 + 日历过滤 + 跨天截断 + 全天事件处理
- [x] 1.4 实现内存缓存（按日期 key）+ clearCache 方法
- [x] 1.5 实现 `selectedCalendarIDs` 属性（UserDefaults 读写 `calendar.selectedIDs`）+ `availableCalendars()` 方法

## 2. ViewModel 层：TimelineViewModel 集成日历数据

- [x] 2.1 新增 `@Published var calendarEvents: [CalendarEvent] = []` 和 `@Published var isCalendarAuthorized: Bool = false`
- [x] 2.2 新增 `@Published var showCalendar: Bool`（从 UserDefaults `calendarOverlay.enabled` 读取，默认 true）
- [x] 2.3 在 `loadTimeline()` 中新增 `async let calendarTask = loadCalendarEvents()` 三路并行加载
- [x] 2.4 实现 `loadCalendarEvents(forceRefresh:)` 私有方法 — 授权检查 + CalendarService 调用
- [x] 2.5 在 `refreshTimeline()` 中追加日历数据的 forceRefresh 刷新

## 3. 视图层：CalendarOverlayView

- [x] 3.1 新建 `app/Hemory/Presentation/Views/CalendarOverlayView.swift`，接收 `events: [CalendarEvent]`、`hourHeight: CGFloat`、`leadingOffset: CGFloat`
- [x] 3.2 实现事件线框渲染 — strokeBorder hemoryBlue 0.6 + 右上角标题 + 最小高度 16pt
- [x] 3.3 实现全天事件窄条渲染（固定 16pt 高度，offset y=0）
- [x] 3.4 在 TimelineView 的 ZStack 中插入 CalendarOverlayView（录音块之上、步数之下）
- [x] 3.5 在 HomeView 的 realTimelineView ZStack 中插入日程块渲染逻辑

## 4. 视图层：图层开关扩展

- [x] 4.1 修改 HealthLayerToggleView — 新增 `showCalendar: Binding<Bool>` 参数 + "日程" calendar 按钮（hemoryBlue）
- [x] 4.2 修改 TimelineView 中 HealthLayerToggleView 调用 — 传入 showCalendar binding + 显示条件加入日历授权判断
- [x] 4.3 在 TimelineView 中添加 showCalendar 的 UserDefaults onChange 持久化

## 5. 视图层：日历源选择页

- [x] 5.1 新建 `app/Hemory/Presentation/Views/CalendarSourcePickerView.swift` — 列出可用日历（按 source 分组）、颜色圆点 + Toggle
- [x] 5.2 实现未授权引导提示 + 跳转系统设置按钮
- [x] 5.3 修改 SettingsView calendarSection — NavigationLink 指向 CalendarSourcePickerView，subtitle 显示已选日历数量

## 6. 下拉刷新 + 离线 Banner

- [x] 6.1 HomeView：ScrollView 添加 `.refreshable { await timelineViewModel.refreshTimeline() }`
- [x] 6.2 HomeView：移除 header 中的黄色 arrow.clockwise 刷新按钮
- [x] 6.3 HomeView：新增 offlineBanner view（wifi.slash + "离线模式 · 显示缓存数据"，hemoryYellow 色调）
- [x] 6.4 HomeView：将 offlineBanner 放在 ScrollView 内容顶部（替代 dateSummaryBar 中的离线文字）
- [x] 6.5 HomeView：从 dateSummaryBar 中移除离线相关 UI（wifi.slash 图标 + "离线缓存"文字）
- [x] 6.6 TimelineView：ScrollView 添加 `.refreshable` + offlineBanner + 从 summaryBar 移除离线文字

## 7. 验证

- [x] 7.1 Xcode 编译通过，无 warning
- [x] 7.2 验证日历未授权时的降级行为（开关隐藏、无报错）
- [x] 7.3 验证下拉刷新触发数据刷新 + 离线 banner 显示/隐藏逻辑
