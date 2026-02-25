# spec.local.iosapp.ui_timeline

> Delta spec: 新增下拉刷新交互、离线提示 banner 独立化、日程数据并行加载集成

## ADDED Requirements

### Requirement: 下拉刷新
iOS App 时间线视图 SHALL 支持自定义下拉刷新交互。

#### Scenario: 下拉触发刷新
- **WHEN** 用户在时间线 ScrollView 中下拉
- **THEN** MUST 通过 `ScrollOffsetObserver`（UIViewRepresentable）使用 KVO 观察底层 UIScrollView 的 `contentOffset` 和 `isDragging`
- **THEN** 下拉距离小于阈值（60pt）时 MUST 显示文字"Pull to refresh timeline"和向下箭头图标
- **THEN** 下拉距离超过阈值时 MUST 显示文字"Release to refresh"和向上箭头图标
- **THEN** 用户松手且已超过阈值时 MUST 显示"Refreshing..."和 ProgressView
- **THEN** MUST 调用 `refreshTimeline()` 并行刷新时间线数据、健康数据和日程数据
- **THEN** 刷新完成后提示 MUST 自动消失

#### Scenario: 下拉提示视觉规格
- **WHEN** 下拉提示显示
- **THEN** MUST 以 `.overlay(alignment: .top)` 覆盖在 ScrollView 顶部
- **THEN** 文字字体 MUST 为 `HemoryFont.caption()`，颜色 MUST 为 `hemoryGray400`
- **THEN** 背景 MUST 为 `hemoryBackground` opacity 0.9
- **THEN** 下拉偏移量小于 10pt 时 MUST NOT 显示提示

#### Scenario: ScrollOffsetObserver 实现
- **WHEN** ScrollView 内容渲染
- **THEN** `ScrollOffsetObserver` MUST 作为 ScrollView 内容的第一个子元素（`frame(height: 0)`）
- **THEN** MUST 向上遍历 UIView 层级找到 UIScrollView
- **THEN** MUST 通过 KVO 观察 `contentOffset`（overscroll 时 y 为负值，取反为正偏移量）和 `isDragging`
- **THEN** MUST 在 Coordinator 的 deinit 中 invalidate 所有 KVO observation

#### Scenario: 刷新成功
- **WHEN** 下拉刷新成功获取服务端数据
- **THEN** MUST 更新时间线显示为最新数据
- **THEN** `isOffline` MUST 设为 false
- **THEN** 离线 banner MUST 自动消失

#### Scenario: 刷新失败
- **WHEN** 下拉刷新请求失败（网络错误等）
- **THEN** MUST 保留当前缓存数据显示
- **THEN** `isOffline` MUST 保持或设为 true
- **THEN** 离线 banner MUST 继续显示

#### Scenario: 仅 HomeView 使用
- **WHEN** 下拉刷新触发
- **THEN** MUST 在 HomeView 中执行（TimelineView 已删除）
- **THEN** MUST 调用 `refreshTimeline()` 并行刷新时间线数据、健康数据和日程数据

### Requirement: 移除 Header 刷新按钮
iOS App HomeView SHALL 移除 header 中的手动刷新按钮。

#### Scenario: Header 布局变更
- **WHEN** HomeView header 渲染
- **THEN** MUST NOT 显示黄色 arrow.clockwise 刷新按钮
- **THEN** header 中其他按钮（侧边栏、日期、录音）MUST 保持不变

### Requirement: 离线提示 Banner
iOS App 时间线视图 SHALL 在离线状态时显示独立的顶部提示条。

#### Scenario: 离线时显示 banner
- **WHEN** `isOffline == true`
- **THEN** MUST 在 ScrollView 内容顶部显示离线提示 banner
- **THEN** banner MUST 显示 wifi.slash 图标和文字"离线模式 · 显示缓存数据"
- **THEN** banner 文字和图标颜色 MUST 为 hemoryYellow
- **THEN** banner 背景 MUST 为 hemoryYellow opacity 0.08
- **THEN** banner 字体 MUST 为 `.system(size: 11)`
- **THEN** banner MUST 水平居中，垂直内边距 6pt

#### Scenario: 在线时隐藏 banner
- **WHEN** `isOffline == false`
- **THEN** MUST NOT 显示离线提示 banner

#### Scenario: 与下拉刷新协调
- **WHEN** 用户在离线状态下拉刷新
- **THEN** 下拉刷新文字提示 MUST 出现在 banner 上方（overlay 层）
- **THEN** banner 随 ScrollView 内容一起下移，视觉自然衔接

#### Scenario: 从 dateSummaryBar 移除离线文字
- **WHEN** dateSummaryBar 渲染
- **THEN** MUST NOT 在 dateSummaryBar 中显示"离线缓存"文字和 wifi.slash 图标
- **THEN** 离线状态仅通过顶部 banner 展示

## MODIFIED Requirements

### Requirement: 初始滚动位置（修改）
iOS App 时间线视图 SHALL 在数据加载完成后自动滚动到起床时间点。

#### Scenario: 数据加载完成后滚动
- **WHEN** 时间线视图首次显示
- **THEN** MUST 等待 `loadTimeline()` 完成（时间线 + 健康数据 + 日历事件全部加载）后再执行滚动
- **THEN** MUST 通过 `.task` 中 `await loadTimeline()` 之后触发滚动，而非 `.onAppear`

#### Scenario: 基于睡眠数据滚动
- **WHEN** HealthKit 有睡眠数据
- **THEN** MUST 取 `healthData.wakeTime`（最后一个 inBed 样本的 endDate）的小时数作为起床时间
- **THEN** MUST 自动滚动到起床时间对应的小时行（`wakeUpHour`）

#### Scenario: 无睡眠数据时使用默认值
- **WHEN** 无睡眠数据（`healthData.wakeTime == nil`）
- **THEN** MUST 使用默认起床时间（UserDefaults `timeline.defaultWakeHour`，未设置时默认 7 点）
- **THEN** MUST 使用 `object(forKey:)` nil 检查，支持用户设置为 0 点

#### Scenario: 默认起床时间可配置
- **WHEN** 用户在设置页面修改默认起床时间
- **THEN** MUST 支持 0-23 小时范围
- **THEN** MUST 通过 `UserConfigService` 同步到 UserDefaults 和 vault config.json
- **THEN** MUST 通过 `defaultWakeHourChanged` 通知全局生效

#### Scenario: 切换日期后重新滚动
- **WHEN** 用户切换时间线日期
- **THEN** MUST 重置 `hasScrolledToWakeHour` 标记
- **THEN** MUST 重新加载数据并在完成后滚动到起床时间位置

#### Scenario: 防止重复滚动
- **WHEN** 数据加载完成且已执行过滚动
- **THEN** MUST 通过 `hasScrolledToWakeHour` 标记防止重复滚动
- **THEN** 仅在切换日期时重置该标记

### Requirement: 时间线图层叠加顺序（新增）
iOS App 时间线视图 SHALL 按固定顺序叠加各图层。

#### Scenario: ZStack 图层顺序（从底到顶）
- **WHEN** 时间线视图渲染
- **THEN** 第 1 层（最底）MUST 为 Hour Grid（24 小时网格行）
- **THEN** 第 2 层 MUST 为 Sleep Overlay（睡眠块，红色透明）
- **THEN** 第 3 层 MUST 为 Segment Color Blocks（录音段色块）
- **THEN** 第 4 层 MUST 为 Cross-Midnight Blocks（前一天跨夜录音块）
- **THEN** 第 5 层 MUST 为 Calendar Overlay（日历事件叠加）
- **THEN** 第 6 层（最顶）MUST 为 Current Time Indicator（当前时间指针，仅当天显示）
- **THEN** Current Time Indicator MUST NOT 被其他图层遮挡

### Requirement: 睡眠占位块始终显示（新增）
iOS App 时间线视图 SHALL 在无睡眠数据时也显示占位睡眠块。

#### Scenario: 无健康数据或未来日期
- **WHEN** 当天无 HealthKit 睡眠数据（包括未来日期）
- **THEN** MUST 在 0:00 到默认起床时间之间显示虚线占位睡眠块（`isFallback = true`）
- **THEN** 占位块 MUST 始终显示，不受 `showSleep` 开关控制
- **THEN** 实际睡眠数据块 MUST 受 `showSleep` 开关控制

### Requirement: 删除 TimelineView（新增）
iOS App SHALL 删除独立的 TimelineView.swift，仅保留 HomeView 中的时间线实现。

#### Scenario: 视图统一
- **WHEN** 用户查看时间线
- **THEN** MUST 通过 HomeView 中的 `realTimelineView` 渲染
- **THEN** MUST NOT 存在独立的 TimelineView.swift 文件
