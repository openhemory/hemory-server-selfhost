//
//  CalendarSyncManager.swift
//  Hemory
//
//  日历同步管理器 - 将系统日历数据同步到本地 SQLite
//

import Foundation
import EventKit
import SQLite3

/// 日历同步管理器
class CalendarSyncManager: ObservableObject {
    static let shared = CalendarSyncManager()
    
    private var db: OpaquePointer?
    private var dbPath: String
    
    @Published var isSyncing = false
    @Published var lastSyncDate: Date?
    @Published var syncError: Error?
    @Published var syncedEventsCount: Int = 0
    
    // MARK: - Initialization
    
    private init() {
        // 获取数据库路径（使用用户隔离目录）
        let fileManager = FileManager.default
        let documentsPath = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let hemoryBase = documentsPath.appendingPathComponent("Hemory")
        let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
        dbPath = hemoryBase.appendingPathComponent("users/\(dirName)/calendar_sync.db").path
        
        // 初始化数据库
        initializeDatabase()
        
        // 加载上次同步时间
        loadLastSyncDate()
    }
    
    deinit {
        closeDatabase()
    }
    
    /// 账号切换时重新初始化：关闭旧 DB，重新计算路径并打开新 DB
    func reinitialize() {
        closeDatabase()
        
        // 重新计算路径
        let fileManager = FileManager.default
        let documentsPath = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let hemoryBase = documentsPath.appendingPathComponent("Hemory")
        let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
        dbPath = hemoryBase.appendingPathComponent("users/\(dirName)/calendar_sync.db").path
        
        initializeDatabase()
        loadLastSyncDate()
    }
    
    // MARK: - Database Setup
    
    /// 初始化数据库
    private func initializeDatabase() {
        // 打开数据库
        if sqlite3_open(dbPath, &db) != SQLITE_OK {
            print("❌ 无法打开数据库")
            return
        }
        
        // 创建表
        createTables()
    }
    
    /// 创建数据库表
    private func createTables() {
        // 日历表
        let createCalendarsTable = """
        CREATE TABLE IF NOT EXISTS calendars (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            type INTEGER NOT NULL,
            color TEXT,
            source_title TEXT,
            allows_modifications INTEGER,
            is_selected INTEGER DEFAULT 0,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );
        """
        
        // 事件表
        let createEventsTable = """
        CREATE TABLE IF NOT EXISTS events (
            id TEXT PRIMARY KEY,
            calendar_id TEXT NOT NULL,
            title TEXT NOT NULL,
            start_date REAL NOT NULL,
            end_date REAL NOT NULL,
            is_all_day INTEGER NOT NULL,
            location TEXT,
            notes TEXT,
            url TEXT,
            has_alarms INTEGER,
            has_recurrence INTEGER,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            FOREIGN KEY (calendar_id) REFERENCES calendars(id) ON DELETE CASCADE
        );
        """
        
        // 参与者表
        let createAttendeesTable = """
        CREATE TABLE IF NOT EXISTS attendees (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            event_id TEXT NOT NULL,
            name TEXT,
            email TEXT,
            is_current_user INTEGER,
            status INTEGER,
            role INTEGER,
            FOREIGN KEY (event_id) REFERENCES events(id) ON DELETE CASCADE
        );
        """
        
        // 同步记录表
        let createSyncHistoryTable = """
        CREATE TABLE IF NOT EXISTS sync_history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            sync_date REAL NOT NULL,
            calendars_count INTEGER,
            events_count INTEGER,
            success INTEGER,
            error_message TEXT
        );
        """
        
        // 创建索引
        let createIndexes = [
            "CREATE INDEX IF NOT EXISTS idx_events_calendar_id ON events(calendar_id);",
            "CREATE INDEX IF NOT EXISTS idx_events_start_date ON events(start_date);",
            "CREATE INDEX IF NOT EXISTS idx_events_end_date ON events(end_date);",
            "CREATE INDEX IF NOT EXISTS idx_attendees_event_id ON attendees(event_id);",
            "CREATE INDEX IF NOT EXISTS idx_calendars_selected ON calendars(is_selected);"
        ]
        
        // 执行创建表语句
        executeSQL(createCalendarsTable)
        executeSQL(createEventsTable)
        executeSQL(createAttendeesTable)
        executeSQL(createSyncHistoryTable)
        
        // 执行创建索引语句
        for indexSQL in createIndexes {
            executeSQL(indexSQL)
        }
    }
    
    /// 执行 SQL 语句
    private func executeSQL(_ sql: String) {
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK {
            if sqlite3_step(statement) != SQLITE_DONE {
                let errorMessage = String(cString: sqlite3_errmsg(db))
                print("❌ SQL 执行失败: \(errorMessage)")
            }
        }
        sqlite3_finalize(statement)
    }
    
    /// 关闭数据库
    private func closeDatabase() {
        if db != nil {
            sqlite3_close(db)
            db = nil
        }
    }
    
    // MARK: - Sync Operations
    
    /// 同步选中的日历数据
    @MainActor
    func syncSelectedCalendars(_ calendars: [EKCalendar], events: [EKEvent]) async throws {
        isSyncing = true
        defer { isSyncing = false }
        
        do {
            // 开始事务
            executeSQL("BEGIN TRANSACTION;")
            
            // 1. 保存日历
            try saveCalendars(calendars)
            
            // 2. 保存事件
            try saveEvents(events)
            
            // 3. 记录同步历史
            recordSyncHistory(calendarsCount: calendars.count, eventsCount: events.count, success: true)
            
            // 提交事务
            executeSQL("COMMIT;")
            
            // 更新状态
            lastSyncDate = Date()
            syncedEventsCount = events.count
            saveLastSyncDate()
            
            print("✅ 同步成功: \(calendars.count) 个日历, \(events.count) 个事件")
            
        } catch {
            // 回滚事务
            executeSQL("ROLLBACK;")
            
            // 记录失败
            recordSyncHistory(calendarsCount: calendars.count, eventsCount: events.count, success: false, error: error)
            
            syncError = error
            throw error
        }
    }
    
    /// 保存日历
    private func saveCalendars(_ calendars: [EKCalendar]) throws {
        let sql = """
        INSERT OR REPLACE INTO calendars 
        (id, title, type, color, source_title, allows_modifications, is_selected, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, 1, ?, ?);
        """
        
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw CalendarSyncError.databaseError("无法准备日历插入语句")
        }
        defer { sqlite3_finalize(statement) }
        
        let now = Date().timeIntervalSince1970
        
        for calendar in calendars {
            sqlite3_reset(statement)
            
            // 绑定参数
            sqlite3_bind_text(statement, 1, (calendar.calendarIdentifier as NSString).utf8String, -1, nil)
            sqlite3_bind_text(statement, 2, (calendar.title as NSString).utf8String, -1, nil)
            sqlite3_bind_int(statement, 3, Int32(calendar.type.rawValue))
            
            if let color = calendar.cgColor {
                let colorString = colorToHex(color)
                sqlite3_bind_text(statement, 4, (colorString as NSString).utf8String, -1, nil)
            } else {
                sqlite3_bind_null(statement, 4)
            }
            
            sqlite3_bind_text(statement, 5, (calendar.source.title as NSString).utf8String, -1, nil)
            sqlite3_bind_int(statement, 6, calendar.allowsContentModifications ? 1 : 0)
            sqlite3_bind_double(statement, 7, now)
            sqlite3_bind_double(statement, 8, now)
            
            // 执行
            if sqlite3_step(statement) != SQLITE_DONE {
                let errorMessage = String(cString: sqlite3_errmsg(db))
                throw CalendarSyncError.databaseError("保存日历失败: \(errorMessage)")
            }
        }
    }
    
    /// 保存事件
    private func saveEvents(_ events: [EKEvent]) throws {
        let sql = """
        INSERT OR REPLACE INTO events 
        (id, calendar_id, title, start_date, end_date, is_all_day, location, notes, url, 
         has_alarms, has_recurrence, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw CalendarSyncError.databaseError("无法准备事件插入语句")
        }
        defer { sqlite3_finalize(statement) }
        
        let now = Date().timeIntervalSince1970
        
        for event in events {
            sqlite3_reset(statement)
            
            // 绑定参数
            sqlite3_bind_text(statement, 1, (event.eventIdentifier as NSString).utf8String, -1, nil)
            sqlite3_bind_text(statement, 2, (event.calendar.calendarIdentifier as NSString).utf8String, -1, nil)
            sqlite3_bind_text(statement, 3, (event.title as NSString).utf8String, -1, nil)
            sqlite3_bind_double(statement, 4, event.startDate.timeIntervalSince1970)
            sqlite3_bind_double(statement, 5, event.endDate.timeIntervalSince1970)
            sqlite3_bind_int(statement, 6, event.isAllDay ? 1 : 0)
            
            if let location = event.location {
                sqlite3_bind_text(statement, 7, (location as NSString).utf8String, -1, nil)
            } else {
                sqlite3_bind_null(statement, 7)
            }
            
            if let notes = event.notes {
                sqlite3_bind_text(statement, 8, (notes as NSString).utf8String, -1, nil)
            } else {
                sqlite3_bind_null(statement, 8)
            }
            
            if let url = event.url {
                sqlite3_bind_text(statement, 9, (url.absoluteString as NSString).utf8String, -1, nil)
            } else {
                sqlite3_bind_null(statement, 9)
            }
            
            sqlite3_bind_int(statement, 10, event.hasAlarms ? 1 : 0)
            sqlite3_bind_int(statement, 11, event.hasRecurrenceRules ? 1 : 0)
            sqlite3_bind_double(statement, 12, now)
            sqlite3_bind_double(statement, 13, now)
            
            // 执行
            if sqlite3_step(statement) != SQLITE_DONE {
                let errorMessage = String(cString: sqlite3_errmsg(db))
                throw CalendarSyncError.databaseError("保存事件失败: \(errorMessage)")
            }
            
            // 保存参与者
            try saveAttendees(for: event)
        }
    }
    
    /// 保存参与者
    private func saveAttendees(for event: EKEvent) throws {
        guard let attendees = event.attendees, !attendees.isEmpty else { return }
        
        // 先删除旧的参与者
        let deleteSQL = "DELETE FROM attendees WHERE event_id = ?;"
        var deleteStatement: OpaquePointer?
        if sqlite3_prepare_v2(db, deleteSQL, -1, &deleteStatement, nil) == SQLITE_OK {
            sqlite3_bind_text(deleteStatement, 1, (event.eventIdentifier as NSString).utf8String, -1, nil)
            sqlite3_step(deleteStatement)
        }
        sqlite3_finalize(deleteStatement)
        
        // 插入新的参与者
        let sql = """
        INSERT INTO attendees (event_id, name, email, is_current_user, status, role)
        VALUES (?, ?, ?, ?, ?, ?);
        """
        
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw CalendarSyncError.databaseError("无法准备参与者插入语句")
        }
        defer { sqlite3_finalize(statement) }
        
        for attendee in attendees {
            sqlite3_reset(statement)
            
            sqlite3_bind_text(statement, 1, (event.eventIdentifier as NSString).utf8String, -1, nil)
            
            if let name = attendee.name {
                sqlite3_bind_text(statement, 2, (name as NSString).utf8String, -1, nil)
            } else {
                sqlite3_bind_null(statement, 2)
            }
            
            let email = attendee.url.absoluteString
            sqlite3_bind_text(statement, 3, (email as NSString).utf8String, -1, nil)
            
            sqlite3_bind_int(statement, 4, attendee.isCurrentUser ? 1 : 0)
            sqlite3_bind_int(statement, 5, Int32(attendee.participantStatus.rawValue))
            sqlite3_bind_int(statement, 6, Int32(attendee.participantRole.rawValue))
            
            if sqlite3_step(statement) != SQLITE_DONE {
                let errorMessage = String(cString: sqlite3_errmsg(db))
                throw CalendarSyncError.databaseError("保存参与者失败: \(errorMessage)")
            }
        }
    }
    
    /// 记录同步历史
    private func recordSyncHistory(calendarsCount: Int, eventsCount: Int, success: Bool, error: Error? = nil) {
        let sql = """
        INSERT INTO sync_history (sync_date, calendars_count, events_count, success, error_message)
        VALUES (?, ?, ?, ?, ?);
        """
        
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(statement) }
        
        sqlite3_bind_double(statement, 1, Date().timeIntervalSince1970)
        sqlite3_bind_int(statement, 2, Int32(calendarsCount))
        sqlite3_bind_int(statement, 3, Int32(eventsCount))
        sqlite3_bind_int(statement, 4, success ? 1 : 0)
        
        if let error = error {
            sqlite3_bind_text(statement, 5, (error.localizedDescription as NSString).utf8String, -1, nil)
        } else {
            sqlite3_bind_null(statement, 5)
        }
        
        sqlite3_step(statement)
    }
    
    // MARK: - Query Operations
    
    /// 获取本地保存的事件
    func fetchLocalEvents(from startDate: Date, to endDate: Date) -> [LocalCalendarEvent] {
        let sql = """
        SELECT e.*, c.title as calendar_title, c.color as calendar_color
        FROM events e
        JOIN calendars c ON e.calendar_id = c.id
        WHERE e.start_date >= ? AND e.end_date <= ?
        ORDER BY e.start_date ASC;
        """
        
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            return []
        }
        defer { sqlite3_finalize(statement) }
        
        sqlite3_bind_double(statement, 1, startDate.timeIntervalSince1970)
        sqlite3_bind_double(statement, 2, endDate.timeIntervalSince1970)
        
        var events: [LocalCalendarEvent] = []
        
        while sqlite3_step(statement) == SQLITE_ROW {
            let event = LocalCalendarEvent(
                id: String(cString: sqlite3_column_text(statement, 0)),
                calendarId: String(cString: sqlite3_column_text(statement, 1)),
                title: String(cString: sqlite3_column_text(statement, 2)),
                startDate: Date(timeIntervalSince1970: sqlite3_column_double(statement, 3)),
                endDate: Date(timeIntervalSince1970: sqlite3_column_double(statement, 4)),
                isAllDay: sqlite3_column_int(statement, 5) == 1,
                location: sqlite3_column_text(statement, 6) != nil ? String(cString: sqlite3_column_text(statement, 6)) : nil,
                notes: sqlite3_column_text(statement, 7) != nil ? String(cString: sqlite3_column_text(statement, 7)) : nil,
                url: sqlite3_column_text(statement, 8) != nil ? String(cString: sqlite3_column_text(statement, 8)) : nil,
                hasAlarms: sqlite3_column_int(statement, 9) == 1,
                hasRecurrence: sqlite3_column_int(statement, 10) == 1,
                calendarTitle: String(cString: sqlite3_column_text(statement, 15)),
                calendarColor: sqlite3_column_text(statement, 16) != nil ? String(cString: sqlite3_column_text(statement, 16)) : nil
            )
            events.append(event)
        }
        
        return events
    }
    
    /// 获取同步统计
    func getSyncStatistics() -> SyncStatistics {
        var stats = SyncStatistics()
        
        // 获取日历数量
        let calendarsSQL = "SELECT COUNT(*) FROM calendars WHERE is_selected = 1;"
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(db, calendarsSQL, -1, &statement, nil) == SQLITE_OK {
            if sqlite3_step(statement) == SQLITE_ROW {
                stats.calendarsCount = Int(sqlite3_column_int(statement, 0))
            }
        }
        sqlite3_finalize(statement)
        
        // 获取事件数量
        let eventsSQL = "SELECT COUNT(*) FROM events;"
        if sqlite3_prepare_v2(db, eventsSQL, -1, &statement, nil) == SQLITE_OK {
            if sqlite3_step(statement) == SQLITE_ROW {
                stats.eventsCount = Int(sqlite3_column_int(statement, 0))
            }
        }
        sqlite3_finalize(statement)
        
        // 获取数据库大小
        if let attributes = try? FileManager.default.attributesOfItem(atPath: dbPath),
           let fileSize = attributes[.size] as? Int64 {
            stats.databaseSize = fileSize
        }
        
        stats.lastSyncDate = lastSyncDate
        
        return stats
    }
    
    /// 清除所有数据
    func clearAllData() throws {
        executeSQL("BEGIN TRANSACTION;")
        executeSQL("DELETE FROM attendees;")
        executeSQL("DELETE FROM events;")
        executeSQL("DELETE FROM calendars;")
        executeSQL("COMMIT;")
        
        syncedEventsCount = 0
        lastSyncDate = nil
        saveLastSyncDate()
    }
    
    // MARK: - Helper Methods
    
    /// 保存上次同步时间
    private func saveLastSyncDate() {
        UserDefaults.standard.set(lastSyncDate, forKey: "calendar_last_sync_date")
    }
    
    /// 加载上次同步时间
    private func loadLastSyncDate() {
        lastSyncDate = UserDefaults.standard.object(forKey: "calendar_last_sync_date") as? Date
    }
    
    /// 颜色转十六进制
    private func colorToHex(_ color: CGColor) -> String {
        guard let components = color.components, components.count >= 3 else {
            return "#000000"
        }
        
        let r = Int(components[0] * 255.0)
        let g = Int(components[1] * 255.0)
        let b = Int(components[2] * 255.0)
        
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

// MARK: - Data Models

/// 本地日历事件
struct LocalCalendarEvent: Identifiable {
    let id: String
    let calendarId: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let location: String?
    let notes: String?
    let url: String?
    let hasAlarms: Bool
    let hasRecurrence: Bool
    let calendarTitle: String
    let calendarColor: String?
}

/// 同步统计
struct SyncStatistics {
    var calendarsCount: Int = 0
    var eventsCount: Int = 0
    var databaseSize: Int64 = 0
    var lastSyncDate: Date?
    
    var databaseSizeFormatted: String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: databaseSize)
    }
}

// MARK: - Errors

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
