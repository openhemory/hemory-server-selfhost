# spec.local.iosapp.ui_calendar-overlay

> 时间线日程叠加视图 — 蓝色线框块渲染、标题显示、图层开关、日历源选择页

## Dependencies

- `spec.local.iosapp.inf_calendar-reader`
- `spec.local.iosapp.ui_timeline`
- `spec.local.iosapp.ui_health-overlay`

## ADDED Requirements

### Requirement: 日程事件线框叠加
iOS App SHALL 在时间线 24h 时间轴上叠加日程事件线框块。

#### Scenario: 显示日程事件块
- **WHEN** 日程叠加开关开启且有日程事件数据
- **THEN** MUST 在时间轴上按事件 startDate/endDate 对应位置绘制线框块
- **THEN** 线框 MUST 使用 `RoundedRectangle.strokeBorder`，颜色为 hemoryBlue opacity 0.6，线宽 1pt，圆角 4pt
- **THEN** 线框 MUST 不填充背景色，保持透明以不遮挡底层录音色块
- **THEN** 线框 MUST 设置 `.allowsHitTesting(false)`

#### Scenario: 显示事件标题
- **WHEN** 日程事件块渲染时
- **THEN** MUST 在线框右上角显示事件标题
- **THEN** 标题字体 MUST 为 `.system(size: 9)`，颜色为 hemoryBlue
- **THEN** 标题 MUST 单行显示，超长时截断（`.lineLimit(1)`）
- **THEN** 标题 MUST 有 3pt 内边距

#### Scenario: 全天事件显示
- **WHEN** 事件为全天事件（`isAllDay == true`）
- **THEN** MUST 在时间线顶部（00:00 位置）显示为固定高度 16pt 的窄条
- **THEN** 窄条样式与普通事件线框一致（蓝色线框 + 右上角标题）

#### Scenario: 事件最小高度
- **WHEN** 事件时长过短导致线框高度小于 16pt
- **THEN** MUST 将线框高度限制为最小 16pt，确保标题可读

#### Scenario: 无日程数据
- **WHEN** 日程叠加开关开启但无日程事件
- **THEN** MUST NOT 显示任何线框
- **THEN** MUST NOT 显示占位或错误提示

### Requirement: 日程叠加渲染层级
iOS App SHALL 将日程叠加层放置在正确的 z-order 位置。

#### Scenario: 渲染顺序
- **WHEN** 时间线视图渲染所有图层
- **THEN** 日程线框 MUST 渲染在录音 segment 色块之上
- **THEN** 日程线框 MUST 渲染在步数柱状图和心率曲线之下
- **THEN** 完整层级从底到顶 MUST 为：hourGrid → Sleep → Segments → Calendar → StepCount → HeartRate → CurrentTime

### Requirement: 日程图层开关
iOS App SHALL 在图层开关栏提供日程叠加的显示/隐藏控制。

#### Scenario: 日程开关 UI
- **WHEN** 日历已授权且有已选日历分类
- **THEN** MUST 在 HealthLayerToggleView 中新增"日程"开关按钮
- **THEN** 按钮图标 MUST 为 `calendar`，标签为"日程"，颜色为 hemoryBlue
- **THEN** 按钮 MUST 与心率/步数/睡眠开关并列显示

#### Scenario: 开关状态持久化
- **WHEN** 用户切换日程开关
- **THEN** MUST 立即更新时间轴显示
- **THEN** MUST 将开关状态持久化到 UserDefaults key `calendarOverlay.enabled`
- **THEN** 下次打开时间线时 MUST 恢复上次的开关状态

#### Scenario: 默认开关状态
- **WHEN** 用户首次使用日程叠加功能
- **THEN** 日程开关 MUST 默认为开启状态

#### Scenario: 日历未授权时隐藏开关
- **WHEN** EventKit 未授权或无已选日历分类
- **THEN** MUST 隐藏日程开关按钮
- **THEN** MUST NOT 显示任何日程相关 UI

### Requirement: 日历源选择页
iOS App SHALL 在设置中提供日历源选择界面。

#### Scenario: 显示可用日历列表
- **WHEN** 用户进入日历源选择页
- **THEN** MUST 列出所有可用日历，按 source.title 分组显示
- **THEN** 每个日历 MUST 显示：日历颜色圆点、日历名称、Toggle 开关

#### Scenario: 切换日历选择
- **WHEN** 用户切换某个日历的 Toggle
- **THEN** MUST 立即更新 CalendarService.selectedCalendarIDs
- **THEN** MUST 清除日历事件缓存

#### Scenario: 未授权时引导
- **WHEN** 用户进入日历源选择页但 EventKit 未授权
- **THEN** MUST 显示授权引导提示
- **THEN** MUST 提供按钮跳转到系统设置

#### Scenario: 设置入口
- **WHEN** 用户在设置页面查看日历 section
- **THEN** MUST 显示 NavigationLink 指向日历源选择页
- **THEN** subtitle MUST 显示已选日历数量（如"已选 3 个日历"）

### Requirement: 日程数据并行加载
iOS App SHALL 在时间线加载时并行加载日程数据。

#### Scenario: 并行加载
- **WHEN** 用户打开或切换日期触发时间线加载
- **THEN** MUST 同时发起时间线数据、健康数据和日程数据的加载请求
- **THEN** 日程数据加载失败 MUST NOT 影响时间线和健康数据正常显示

#### Scenario: 刷新时重新加载
- **WHEN** 用户触发下拉刷新
- **THEN** MUST 以 `forceRefresh: true` 重新查询日程数据
- **THEN** 刷新完成后 MUST 更新时间线上的日程叠加显示
