# spec.local.iosapp.inf_calendar-reader

> EventKit 日历读取服务 — 授权、查询当日事件、内存缓存、日历分类选择持久化

## Dependencies

- `spec.local.iosapp.ui_timeline`

## ADDED Requirements

### Requirement: EventKit 授权管理
CalendarService SHALL 管理 EventKit 日历访问授权。

#### Scenario: 请求日历授权
- **WHEN** App 首次需要读取日历数据
- **THEN** MUST 调用 `EKEventStore.requestFullAccessToEvents` 请求授权
- **THEN** MUST 等待用户授权结果后再执行查询

#### Scenario: 授权被拒绝
- **WHEN** 用户拒绝日历访问权限
- **THEN** MUST 返回空事件数组
- **THEN** MUST NOT 显示错误提示
- **THEN** 日程图层开关 MUST 自动隐藏

#### Scenario: 授权状态检查
- **WHEN** 需要判断日历功能是否可用
- **THEN** MUST 提供 `isAuthorized` 属性，反映当前 EventKit 授权状态

### Requirement: 日历事件查询
CalendarService SHALL 查询指定日期的日历事件。

#### Scenario: 查询当日事件
- **WHEN** 调用 `loadEvents(for: dateString)` 查询某日事件
- **THEN** MUST 使用 `EKEventStore.predicateForEvents` 构建查询谓词，范围为当日 00:00~23:59:59
- **THEN** MUST 仅返回用户已选择的日历分类中的事件
- **THEN** 返回结果 MUST 按 startDate 升序排列

#### Scenario: 全天事件处理
- **WHEN** 查询结果包含全天事件（`isAllDay == true`）
- **THEN** MUST 将全天事件包含在返回结果中
- **THEN** 全天事件的 startDate/endDate MUST 设为当日 00:00~23:59:59

#### Scenario: 跨天事件截断
- **WHEN** 事件时间跨越当日边界
- **THEN** MUST 将 startDate 截断到当日 00:00（如果事件从前一天开始）
- **THEN** MUST 将 endDate 截断到当日 23:59:59（如果事件延伸到后一天）

#### Scenario: 无选中日历
- **WHEN** 用户未选择任何日历分类（selectedCalendarIDs 为空）
- **THEN** MUST 返回空数组

### Requirement: 事件缓存
CalendarService SHALL 对查询结果进行内存缓存。

#### Scenario: 缓存命中
- **WHEN** 对同一日期重复调用 `loadEvents` 且 `forceRefresh == false`
- **THEN** MUST 直接返回缓存数据，不重复查询 EventKit

#### Scenario: 强制刷新
- **WHEN** 调用 `loadEvents(for:, forceRefresh: true)`
- **THEN** MUST 忽略缓存，重新查询 EventKit
- **THEN** MUST 用新结果更新缓存

#### Scenario: 缓存清除
- **WHEN** 调用 `clearCache(for: dateString)`
- **THEN** MUST 清除指定日期的缓存
- **WHEN** 调用 `clearCache()` 无参数
- **THEN** MUST 清除所有缓存

### Requirement: 日历分类选择持久化
CalendarService SHALL 持久化用户选择的日历分类。

#### Scenario: 读取已选日历
- **WHEN** 读取 `selectedCalendarIDs`
- **THEN** MUST 从 UserDefaults key `calendar.selectedIDs` 读取 `[String]`
- **THEN** 如果 key 不存在，MUST 返回空集合

#### Scenario: 保存已选日历
- **WHEN** 设置 `selectedCalendarIDs`
- **THEN** MUST 将值写入 UserDefaults key `calendar.selectedIDs`
- **THEN** MUST 清除所有日期的事件缓存（因为过滤条件变化）

#### Scenario: 列出可用日历
- **WHEN** 调用 `availableCalendars()`
- **THEN** MUST 返回 `EKEventStore.calendars(for: .event)` 的所有日历
- **THEN** 每个日历 MUST 包含 calendarIdentifier、title、source.title、cgColor

### Requirement: 线程安全
CalendarService SHALL 以 actor 模式保证线程安全。

#### Scenario: 并发访问
- **WHEN** 多个任务同时调用 CalendarService 方法
- **THEN** MUST 通过 Swift actor 隔离保证串行访问
- **THEN** MUST NOT 出现数据竞争
