# 日历 SQLite 同步功能使用指南

## 📋 概述

`CalendarSyncManager` 提供了将 iOS 系统日历数据同步保存到本地 SQLite 数据库的功能，支持离线访问和数据持久化。

---

## 🗄️ 数据库结构

### 数据库位置
```
Documents/calendar_sync.db
```

### 表结构

#### 1. calendars (日历表)
```sql
CREATE TABLE calendars (
    id TEXT PRIMARY KEY,                    -- 日历唯一标识
    title TEXT NOT NULL,                    -- 日历名称
    type INTEGER NOT NULL,                  -- 日历类型
    color TEXT,                             -- 日历颜色 (十六进制)
    source_title TEXT,                      -- 来源标题
    allows_modifications INTEGER,           -- 是否可修改
    is_selected INTEGER DEFAULT 0,          -- 是否被选中
    created_at REAL NOT NULL,               -- 创建时间
    updated_at REAL NOT NULL                -- 更新时间
);
```

#### 2. events (事件表)
```sql
CREATE TABLE events (
    id TEXT PRIMARY KEY,                    -- 事件唯一标识
    calendar_id TEXT NOT NULL,              -- 所属日历ID (外键)
    title TEXT NOT NULL,                    -- 事件标题
    start_date REAL NOT NULL,               -- 开始时间
    end_date REAL NOT NULL,                 -- 结束时间
    is_all_day INTEGER NOT NULL,            -- 是否全天
    location TEXT,                          -- 地点
    notes TEXT,                             -- 备注
    url TEXT,                               -- 关联链接
    has_alarms INTEGER,                     -- 是否有提醒
    has_recurrence INTEGER,                 -- 是否重复
    created_at REAL NOT NULL,               -- 创建时间
    updated_at REAL NOT NULL,               -- 更新时间
    FOREIGN KEY (calendar_id) REFERENCES calendars(id) ON DELETE CASCADE
);
```

#### 3. attendees (参与者表)
```sql
CREATE TABLE attendees (
    id INTEGER PRIMARY KEY AUTOINCREMENT,   -- 自增主键
    event_id TEXT NOT NULL,                 -- 所属事件ID (外键)
    name TEXT,                              -- 参与者姓名
    email TEXT,                             -- 参与者邮箱
    is_current_user INTEGER,                -- 是否当前用户
    status INTEGER,                         -- 参与状态
    role INTEGER,                           -- 参与角色
    FOREIGN KEY (event_id) REFERENCES events(id) ON DELETE CASCADE
);
```

#### 4. sync_history (同步历史表)
```sql
CREATE TABLE sync_history (
    id INTEGER PRIMARY KEY AUTOINCREMENT,   -- 自增主键
    sync_date REAL NOT NULL,                -- 同步时间
    calendars_count INTEGER,                -- 日历数量
    events_count INTEGER,                   -- 事件数量
    success INTEGER,                        -- 是否成功
    error_message TEXT                      -- 错误信息
);
```

### 索引
- `idx_events_calendar_id` - 事件按日历ID索引
- `idx_events_start_date` - 事件按开始时间索引
- `idx_events_end_date` - 事件按结束时间索引
- `idx_attendees_event_id` - 参与者按事件ID索引
- `idx_calendars_selected` - 日历按选中状态索引

---

## 🔧 核心功能

### 1. 同步日历数据

```swift
let syncManager = CalendarSyncManager.shared

// 同步选中的日历和事件
try await syncManager.syncSelectedCalendars(
    selectedCalendars,
    events: calendarManager.events
)
```

**功能**:
- 将选中的日历保存到 SQLite
- 将事件保存到 SQLite
- 保存参与者信息
- 使用事务保证数据一致性
- 记录同步历史

### 2. 查询本地事件

```swift
// 查询指定日期范围的事件
let startDate = Date().addingTimeInterval(-30 * 24 * 3600)  // 30天前
let endDate = Date().addingTimeInterval(30 * 24 * 3600)     // 30天后

let localEvents = syncManager.fetchLocalEvents(
    from: startDate,
    to: endDate
)

// 遍历事件
for event in localEvents {
    print("事件: \(event.title)")
    print("时间: \(event.startDate) - \(event.endDate)")
    print("日历: \(event.calendarTitle)")
    if let location = event.location {
        print("地点: \(location)")
    }
}
```

### 3. 获取同步统计

```swift
let stats = syncManager.getSyncStatistics()

print("已同步日历: \(stats.calendarsCount) 个")
print("已同步事件: \(stats.eventsCount) 个")
print("数据库大小: \(stats.databaseSizeFormatted)")

if let lastSync = stats.lastSyncDate {
    print("上次同步: \(lastSync)")
}
```

### 4. 清除所有数据

```swift
try syncManager.clearAllData()
print("所有同步数据已清除")
```

---

## 📊 数据模型

### LocalCalendarEvent (本地事件)

```swift
struct LocalCalendarEvent: Identifiable {
    let id: String                  // 事件ID
    let calendarId: String          // 所属日历ID
    let title: String               // 事件标题
    let startDate: Date             // 开始时间
    let endDate: Date               // 结束时间
    let isAllDay: Bool              // 是否全天
    let location: String?           // 地点
    let notes: String?              // 备注
    let url: String?                // 关联链接
    let hasAlarms: Bool             // 是否有提醒
    let hasRecurrence: Bool         // 是否重复
    let calendarTitle: String       // 日历名称
    let calendarColor: String?      // 日历颜色
}
```

### SyncStatistics (同步统计)

```swift
struct SyncStatistics {
    var calendarsCount: Int         // 已同步日历数量
    var eventsCount: Int            // 已同步事件数量
    var databaseSize: Int64         // 数据库大小 (字节)
    var lastSyncDate: Date?         // 上次同步时间
    var databaseSizeFormatted: String  // 格式化的数据库大小
}
```

---

## 🔄 完整使用流程

### 1. 在 CalendarSourceView 中集成

```swift
import SwiftUI
import EventKit

struct CalendarSourceView: View {
    @StateObject private var calendarManager = CalendarManager.shared
    @StateObject private var syncManager = CalendarSyncManager.shared
    
    @State private var selectedCalendars: Set<String> = []
    @State private var showSyncSuccess = false
    
    var body: some View {
        VStack {
            // 日历列表
            List {
                ForEach(calendarManager.calendars, id: \.calendarIdentifier) { calendar in
                    CalendarRow(
                        calendar: calendar,
                        isSelected: selectedCalendars.contains(calendar.calendarIdentifier)
                    )
                    .onTapGesture {
                        toggleSelection(calendar)
                    }
                }
            }
            
            // 同步按钮
            Button(action: syncToLocal) {
                HStack {
                    if syncManager.isSyncing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.down.circle.fill")
                    }
                    Text("同步到本地")
                }
            }
            .disabled(selectedCalendars.isEmpty || syncManager.isSyncing)
            
            // 统计信息
            if let lastSync = syncManager.lastSyncDate {
                Text("上次同步: \(lastSync, style: .relative)")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .alert("同步成功", isPresented: $showSyncSuccess) {
            Button("确定", role: .cancel) { }
        } message: {
            let stats = syncManager.getSyncStatistics()
            Text("已同步 \(stats.eventsCount) 个事件")
        }
    }
    
    private func toggleSelection(_ calendar: EKCalendar) {
        if selectedCalendars.contains(calendar.calendarIdentifier) {
            selectedCalendars.remove(calendar.calendarIdentifier)
        } else {
            selectedCalendars.insert(calendar.calendarIdentifier)
        }
    }
    
    private func syncToLocal() {
        Task {
            do {
                // 获取选中的日历
                let selected = calendarManager.calendars.filter {
                    selectedCalendars.contains($0.calendarIdentifier)
                }
                
                // 同步
                try await syncManager.syncSelectedCalendars(
                    selected,
                    events: calendarManager.events
                )
                
                showSyncSuccess = true
            } catch {
                print("同步失败: \(error)")
            }
        }
    }
}
```

### 2. 查询本地数据

```swift
struct LocalEventsView: View {
    @StateObject private var syncManager = CalendarSyncManager.shared
    @State private var localEvents: [LocalCalendarEvent] = []
    
    var body: some View {
        List(localEvents) { event in
            VStack(alignment: .leading) {
                Text(event.title)
                    .font(.headline)
                
                Text("\(event.startDate, style: .date) \(event.startDate, style: .time)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                
                if let location = event.location {
                    Label(location, systemImage: "location")
                        .font(.caption)
                }
            }
        }
        .onAppear {
            loadLocalEvents()
        }
    }
    
    private func loadLocalEvents() {
        let startDate = Date().addingTimeInterval(-30 * 24 * 3600)
        let endDate = Date().addingTimeInterval(30 * 24 * 3600)
        localEvents = syncManager.fetchLocalEvents(from: startDate, to: endDate)
    }
}
```

---

## ✨ 特性

### 数据完整性
- ✅ **事务支持** - 使用 SQLite 事务保证数据一致性
- ✅ **外键约束** - 级联删除，删除日历时自动删除相关事件
- ✅ **错误处理** - 完整的错误信息和回滚机制

### 性能优化
- ✅ **索引优化** - 为常用查询字段创建索引
- ✅ **批量操作** - 使用事务批量插入数据
- ✅ **查询优化** - JOIN 查询减少数据库访问次数

### 数据管理
- ✅ **同步历史** - 记录每次同步的详细信息
- ✅ **统计信息** - 实时数据统计和数据库大小
- ✅ **数据清理** - 支持清除所有同步数据

### 离线访问
- ✅ **本地存储** - 数据保存在本地 SQLite
- ✅ **无需网络** - 查询本地数据不需要网络连接
- ✅ **数据持久化** - 应用重启后数据保留

---

## 🔐 数据安全

### 存储位置
- 数据库文件存储在应用的 Documents 目录
- 受 iOS 沙盒保护，其他应用无法访问
- 支持 iCloud 备份（如果用户启用）

### 数据隐私
- 只同步用户选中的日历
- 不会上传到任何服务器
- 完全本地存储

---

## 🐛 错误处理

### CalendarSyncError

```swift
enum CalendarSyncError: LocalizedError {
    case databaseError(String)
    case syncFailed(String)
    
    var errorDescription: String? {
        switch self {
        case .databaseError(let message):
            return "数据库错误: \(message)"
        case .syncFailed(let message):
            return "同步失败: \(message)"
        }
    }
}
```

### 错误处理示例

```swift
do {
    try await syncManager.syncSelectedCalendars(calendars, events: events)
} catch let error as CalendarSyncError {
    switch error {
    case .databaseError(let message):
        print("数据库错误: \(message)")
    case .syncFailed(let message):
        print("同步失败: \(message)")
    }
} catch {
    print("未知错误: \(error)")
}
```

---

## 📝 最佳实践

### 1. 定期同步
```swift
// 建议每天同步一次
Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { _ in
    Task {
        try? await syncManager.syncSelectedCalendars(calendars, events: events)
    }
}
```

### 2. 增量同步
```swift
// 只同步有变化的数据
if let lastSync = syncManager.lastSyncDate {
    // 获取上次同步后的新事件
    let newEvents = events.filter { $0.creationDate ?? Date.distantPast > lastSync }
    try await syncManager.syncSelectedCalendars(calendars, events: newEvents)
}
```

### 3. 数据清理
```swift
// 定期清理旧数据
func cleanOldEvents() {
    let threeMonthsAgo = Date().addingTimeInterval(-90 * 24 * 3600)
    // 删除3个月前的事件
    // 注意：需要自己实现删除逻辑
}
```

### 4. 监控数据库大小
```swift
let stats = syncManager.getSyncStatistics()
if stats.databaseSize > 100 * 1024 * 1024 {  // 100MB
    print("⚠️ 数据库过大，建议清理")
}
```

---

## 🎯 使用场景

### 1. 离线查看日历
用户可以在没有网络的情况下查看已同步的日历事件。

### 2. 快速搜索
从本地数据库搜索事件比从系统日历搜索更快。

### 3. 数据分析
可以对同步的数据进行统计分析，如事件分布、时间统计等。

### 4. 数据备份
作为系统日历的本地备份，防止数据丢失。

---

## 📚 相关文件

- `CalendarSyncManager.swift` - 同步管理器实现
- `CalendarManager.swift` - 系统日历管理器
- `CalendarSourceView.swift` - 日历源管理界面
- `CALENDAR_USAGE_GUIDE.md` - 日历功能使用指南

---

## 🎊 总结

`CalendarSyncManager` 提供了完整的日历数据本地同步功能：

✅ **完整的数据库结构** - 4个表，5个索引  
✅ **事务支持** - 保证数据一致性  
✅ **外键约束** - 级联删除  
✅ **性能优化** - 索引和批量操作  
✅ **错误处理** - 完整的错误信息  
✅ **统计功能** - 实时数据统计  
✅ **离线访问** - 无需网络连接  
✅ **数据持久化** - 应用重启后保留  

现在可以在应用中集成同步功能，为用户提供更好的离线体验！
