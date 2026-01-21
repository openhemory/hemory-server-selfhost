# 日历管理功能使用文档

## 概述

Hemory 现已集成完整的 iOS 日历管理功能，支持：
- ✅ 请求和管理日历访问权限
- ✅ 获取所有日历源
- ✅ 获取前后 30 天（可自定义）的日历事件
- ✅ 查看事件详细信息
- ✅ 统计分析日历数据

---

## 功能特性

### 1. 权限管理
- 自动检测日历授权状态
- 支持 iOS 17+ 的完全访问权限
- 向下兼容旧版本 iOS
- 友好的权限请求界面

### 2. 日历源管理
- 获取所有可用日历源
- 显示日历颜色、来源、类型
- 支持多选日历
- 全选/取消全选功能

### 3. 事件获取
- **前后 N 天事件**：可自定义天数范围（7-90天）
- **今天事件**：快速获取当天所有事件
- **自定义日期范围**：指定开始和结束日期
- **按日历筛选**：只获取选中日历的事件

### 4. 事件详情
- 标题、时间、时长
- 位置信息
- 备注内容
- 参与者列表
- 重复规则
- 提醒设置
- 相关链接

### 5. 统计分析
- 总事件数
- 全天事件数量
- 有位置信息的事件
- 有备注的事件
- 重复事件数量
- 按日历分布统计

---

## 使用方法

### 方法 1：使用完整的日历管理界面

```swift
import SwiftUI

struct MyView: View {
    @State private var showingCalendar = false
    
    var body: some View {
        Button("打开日历管理") {
            showingCalendar = true
        }
        .sheet(isPresented: $showingCalendar) {
            CalendarSourceView()
        }
    }
}
```

### 方法 2：使用 CalendarManager 直接获取数据

```swift
import SwiftUI

struct MyView: View {
    @StateObject private var calendarManager = CalendarManager.shared
    
    var body: some View {
        VStack {
            Button("获取今天的事件") {
                Task {
                    do {
                        // 1. 请求权限（如果需要）
                        if !calendarManager.hasAccess {
                            try await calendarManager.requestAccess()
                        }
                        
                        // 2. 获取日历列表
                        try await calendarManager.fetchCalendars()
                        
                        // 3. 获取今天的事件
                        let events = try await calendarManager.fetchTodayEvents()
                        
                        // 4. 处理事件
                        for event in events {
                            print("事件: \(event.title ?? "")")
                            print("时间: \(event.startDate) - \(event.endDate)")
                        }
                    } catch {
                        print("错误: \(error)")
                    }
                }
            }
        }
    }
}
```

### 方法 3：获取前后 30 天的事件

```swift
Task {
    do {
        // 请求权限
        try await calendarManager.requestAccess()
        
        // 获取日历列表
        try await calendarManager.fetchCalendars()
        
        // 获取前后 30 天的事件
        try await calendarManager.fetchEvents(daysRange: 30)
        
        // 访问事件
        let events = calendarManager.events
        print("找到 \(events.count) 个事件")
        
        // 获取统计信息
        let stats = calendarManager.getStatistics(for: events)
        print("总事件数: \(stats.totalEvents)")
        print("全天事件: \(stats.allDayEvents)")
    } catch {
        print("错误: \(error)")
    }
}
```

### 方法 4：获取指定日期范围的事件

```swift
Task {
    do {
        try await calendarManager.requestAccess()
        try await calendarManager.fetchCalendars()
        
        // 获取本周的事件
        let calendar = Calendar.current
        let now = Date()
        let startOfWeek = calendar.date(from: calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now))!
        let endOfWeek = calendar.date(byAdding: .day, value: 7, to: startOfWeek)!
        
        let events = try await calendarManager.fetchEvents(
            from: startOfWeek,
            to: endOfWeek
        )
        
        print("本周有 \(events.count) 个事件")
    } catch {
        print("错误: \(error)")
    }
}
```

### 方法 5：只获取特定日历的事件

```swift
Task {
    do {
        try await calendarManager.requestAccess()
        try await calendarManager.fetchCalendars()
        
        // 筛选特定日历（例如：工作日历）
        let workCalendars = calendarManager.calendars.filter { 
            $0.title.contains("工作") 
        }
        
        // 只获取工作日历的事件
        try await calendarManager.fetchEvents(
            for: workCalendars,
            daysRange: 30
        )
        
        print("工作日历有 \(calendarManager.events.count) 个事件")
    } catch {
        print("错误: \(error)")
    }
}
```

---

## API 参考

### CalendarManager

#### 属性
```swift
@Published var authorizationStatus: EKAuthorizationStatus  // 授权状态
@Published var calendars: [EKCalendar]                     // 日历列表
@Published var events: [EKEvent]                           // 事件列表
@Published var isLoading: Bool                             // 加载状态
@Published var error: CalendarError?                       // 错误信息
var hasAccess: Bool                                        // 是否有权限
```

#### 方法

**权限管理**
```swift
func requestAccess() async throws
func updateAuthorizationStatus()
```

**日历管理**
```swift
func fetchCalendars() async throws
func getCalendarInfo(_ calendar: EKCalendar) -> CalendarInfo
```

**事件获取**
```swift
// 获取前后 N 天的事件
func fetchEvents(for calendars: [EKCalendar]? = nil, daysRange: Int = 30) async throws

// 获取指定日期范围的事件
func fetchEvents(from startDate: Date, to endDate: Date, calendars: [EKCalendar]? = nil) async throws -> [EKEvent]

// 获取今天的事件
func fetchTodayEvents(calendars: [EKCalendar]? = nil) async throws -> [EKEvent]
```

**事件详情**
```swift
func getEventDetails(_ event: EKEvent) -> EventDetails
```

**统计分析**
```swift
func getStatistics(for events: [EKEvent]) -> CalendarStatistics
```

---

## 数据模型

### CalendarInfo
```swift
struct CalendarInfo {
    let identifier: String              // 日历 ID
    let title: String                   // 日历名称
    let type: EKCalendarType           // 日历类型
    let color: CGColor?                // 日历颜色
    let source: String                 // 日历来源
    let allowsContentModifications: Bool // 是否可修改
}
```

### EventDetails
```swift
struct EventDetails {
    let identifier: String              // 事件 ID
    let title: String                   // 标题
    let startDate: Date                // 开始时间
    let endDate: Date                  // 结束时间
    let isAllDay: Bool                 // 是否全天
    let location: String?              // 位置
    let notes: String?                 // 备注
    let url: URL?                      // 链接
    let calendar: String               // 所属日历
    let calendarColor: CGColor?        // 日历颜色
    let hasAlarms: Bool                // 是否有提醒
    let hasRecurrenceRules: Bool       // 是否重复
    let attendees: [AttendeeInfo]      // 参与者列表
    
    var duration: TimeInterval         // 时长（秒）
    var durationString: String         // 时长字符串
}
```

### CalendarStatistics
```swift
struct CalendarStatistics {
    let totalEvents: Int                    // 总事件数
    let allDayEvents: Int                   // 全天事件数
    let eventsWithLocation: Int             // 有位置的事件数
    let eventsWithNotes: Int                // 有备注的事件数
    let recurringEvents: Int                // 重复事件数
    let eventsByCalendar: [String: Int]     // 按日历分布
}
```

---

## 错误处理

```swift
enum CalendarError: LocalizedError {
    case noAccess              // 没有权限
    case accessDenied          // 权限被拒绝
    case authorizationFailed   // 授权失败
    case fetchFailed           // 获取失败
    case invalidDateRange      // 无效日期范围
}
```

使用示例：
```swift
do {
    try await calendarManager.requestAccess()
} catch CalendarError.accessDenied {
    print("用户拒绝了日历访问")
} catch CalendarError.authorizationFailed(let error) {
    print("授权失败: \(error)")
} catch {
    print("未知错误: \(error)")
}
```

---

## 权限说明

应用已在 `Info.plist` 中配置了日历权限说明：

```xml
<key>NSCalendarsFullAccessUsageDescription</key>
<string>需要访问您的日历，用于添加和管理事件。</string>
```

iOS 17+ 支持两种权限级别：
- **完全访问** (Full Access)：可读写所有日历数据
- **仅写入** (Write Only)：只能创建事件，不能读取

---

## 界面预览

### 1. 日历源管理界面
- 显示所有可用日历
- 支持多选
- 显示日历颜色和来源
- 可调整日期范围（7-90天）

### 2. 事件列表界面
- 按日期分组显示
- 显示时间、标题、位置
- 全天事件标记
- 日历颜色条

### 3. 事件详情界面
- 完整的事件信息
- 参与者列表
- 位置、备注、链接
- 提醒和重复规则

### 4. 统计界面
- 总览统计
- 按日历分布
- 可视化数据展示

---

## 最佳实践

### 1. 权限请求时机
```swift
// ✅ 好的做法：在用户需要时请求
Button("查看我的日历") {
    Task {
        try? await calendarManager.requestAccess()
    }
}

// ❌ 不好的做法：应用启动时立即请求
.onAppear {
    Task {
        try? await calendarManager.requestAccess()
    }
}
```

### 2. 错误处理
```swift
// ✅ 好的做法：提供友好的错误提示
do {
    try await calendarManager.fetchEvents()
} catch {
    showAlert(message: "无法获取日历事件，请检查权限设置")
}
```

### 3. 性能优化
```swift
// ✅ 好的做法：只获取需要的日历
let selectedCalendars = calendars.filter { selectedIDs.contains($0.identifier) }
try await calendarManager.fetchEvents(for: selectedCalendars, daysRange: 7)

// ❌ 不好的做法：总是获取所有日历的所有事件
try await calendarManager.fetchEvents(daysRange: 365)
```

---

## 示例场景

### 场景 1：显示今天的日程
```swift
struct TodayScheduleView: View {
    @StateObject private var calendarManager = CalendarManager.shared
    @State private var todayEvents: [EKEvent] = []
    
    var body: some View {
        List(todayEvents, id: \.eventIdentifier) { event in
            VStack(alignment: .leading) {
                Text(event.title ?? "")
                    .font(.headline)
                Text("\(event.startDate.formatted(.dateTime.hour().minute()))")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .task {
            do {
                try await calendarManager.requestAccess()
                try await calendarManager.fetchCalendars()
                todayEvents = try await calendarManager.fetchTodayEvents()
            } catch {
                print("Error: \(error)")
            }
        }
    }
}
```

### 场景 2：日历事件提醒
```swift
func checkUpcomingEvents() async {
    do {
        let events = try await calendarManager.fetchTodayEvents()
        let now = Date()
        
        // 查找接下来 1 小时内的事件
        let upcomingEvents = events.filter { event in
            let timeUntilEvent = event.startDate.timeIntervalSince(now)
            return timeUntilEvent > 0 && timeUntilEvent < 3600
        }
        
        if !upcomingEvents.isEmpty {
            showNotification("您有 \(upcomingEvents.count) 个即将开始的事件")
        }
    } catch {
        print("Error: \(error)")
    }
}
```

---

## 文件结构

```
Hemory/
├── Services/
│   └── Calendar/
│       └── CalendarManager.swift          # 日历管理器
└── Views/
    └── Calendar/
        ├── CalendarSourceView.swift       # 日历源管理界面
        └── CalendarIntegrationExample.swift # 集成示例
```

---

## 总结

✅ **已实现的功能**
- 完整的日历权限管理
- 获取所有日历源
- 获取前后 30 天（可自定义）的事件
- 事件详情查看
- 统计分析功能
- 友好的用户界面

🎯 **使用场景**
- 查看用户的日程安排
- 分析用户的时间分配
- 提供基于日历的智能提醒
- 与录音功能结合，记录会议内容

📚 **参考资料**
- Apple EventKit 文档
- iOS 日历权限最佳实践
- SwiftUI 异步编程指南
