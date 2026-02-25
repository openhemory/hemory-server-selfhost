## Why

时间线目前只展示录音和健康数据，缺少用户日程上下文。叠加日历事件后，用户可以直观看到"这段录音发生在什么会议/活动中"，大幅提升回忆效率。同时，当前刷新操作依赖 header 按钮，不符合 iOS 用户习惯；离线提示嵌在摘要栏中不够醒目，需要统一优化交互体验。

## What Changes

- 新增 EventKit 日历读取服务，授权后查询当日事件，按用户选择的日历分类过滤
- 新增日程叠加图层，在时间线录音块之上以蓝色线框显示日程事件，标题在右上角
- 新增日历源选择页面，在设置中让用户勾选需要叠加的日历分类
- 扩展图层开关栏，新增"日程"开关按钮
- 时间线 ScrollView 增加下拉刷新（`.refreshable`），替代 header 中的刷新按钮
- 离线提示从摘要栏移到 ScrollView 顶部，作为独立 banner，与下拉刷新区域协调

## Capabilities

### New Capabilities
- `local/iosapp/inf_calendar-reader`: EventKit 日历读取服务 — 授权、查询当日事件、内存缓存、日历分类选择持久化（参照 inf_healthkit-reader 模式）
- `local/iosapp/ui_calendar-overlay`: 时间线日程叠加视图 — 蓝色线框块渲染、标题显示、图层开关、日历源选择页

### Modified Capabilities
- `local/iosapp/ui_timeline`: 新增下拉刷新交互（替代 header 刷新按钮）、离线提示 banner 独立化、日程数据并行加载集成

## Impact

- iOS App 端改动，不涉及 Watch/Router/Vault/Worker
- 新增 EventKit 框架依赖（Info.plist 已有 `NSCalendarsFullAccessUsageDescription`）
- TimelineViewModel 新增日历数据属性和并行加载逻辑
- HomeView header 布局变化（移除刷新按钮）
- HealthLayerToggleView 扩展（新增日程开关）
- SettingsView 日历 section 指向新的日历源选择页
