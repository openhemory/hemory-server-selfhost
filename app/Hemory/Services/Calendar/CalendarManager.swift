//
//  CalendarManager.swift
//  Hemory
//
//  日历管理器 - 管理 iOS 日历权限和数据获取
//

import Foundation
import EventKit
import Combine

/// 日历管理器
@MainActor
class CalendarManager: ObservableObject {
    static let shared = CalendarManager()
    
    private let eventStore = EKEventStore()
    
    // MARK: - Published Properties
    
    @Published var authorizationStatus: EKAuthorizationStatus = .notDetermined
    @Published var calendars: [EKCalendar] = []
    @Published var events: [EKEvent] = []
    @Published var isLoading = false
    @Published var error: CalendarError?
    
    // MARK: - Initialization
    
    private init() {
        updateAuthorizationStatus()
    }
    
    // MARK: - Authorization
    
    /// 更新授权状态
    func updateAuthorizationStatus() {
        if #available(iOS 17.0, *) {
            authorizationStatus = EKEventStore.authorizationStatus(for: .event)
        } else {
            authorizationStatus = EKEventStore.authorizationStatus(for: .event)
        }
    }
    
    /// 请求日历访问权限
    func requestAccess() async throws {
        do {
            if #available(iOS 17.0, *) {
                let granted = try await eventStore.requestFullAccessToEvents()
                if granted {
                    authorizationStatus = .fullAccess
                } else {
                    authorizationStatus = .denied
                    throw CalendarError.accessDenied
                }
            } else {
                let granted = try await eventStore.requestAccess(to: .event)
                if granted {
                    authorizationStatus = .authorized
                } else {
                    authorizationStatus = .denied
                    throw CalendarError.accessDenied
                }
            }
        } catch {
            throw CalendarError.authorizationFailed(error)
        }
    }
    
    /// 检查是否有权限
    var hasAccess: Bool {
        if #available(iOS 17.0, *) {
            return authorizationStatus == .fullAccess || authorizationStatus == .writeOnly
        } else {
            return authorizationStatus == .authorized
        }
    }
    
    // MARK: - Calendar Sources
    
    /// 获取所有日历源
    func fetchCalendars() async throws {
        guard hasAccess else {
            throw CalendarError.noAccess
        }
        
        isLoading = true
        defer { isLoading = false }
        
        do {
            let allCalendars = eventStore.calendars(for: .event)
            calendars = allCalendars
        } catch {
            throw CalendarError.fetchFailed(error)
        }
    }
    
    /// 获取指定日历源的信息
    func getCalendarInfo(_ calendar: EKCalendar) -> CalendarInfo {
        return CalendarInfo(
            identifier: calendar.calendarIdentifier,
            title: calendar.title,
            type: calendar.type,
            color: calendar.cgColor,
            source: calendar.source.title,
            allowsContentModifications: calendar.allowsContentModifications
        )
    }
    
    // MARK: - Events Fetching
    
    /// 获取前后30天的日历事件
    func fetchEvents(for calendars: [EKCalendar]? = nil, daysRange: Int = 30) async throws {
        guard hasAccess else {
            throw CalendarError.noAccess
        }
        
        isLoading = true
        defer { isLoading = false }
        
        // 计算日期范围：前后30天
        let calendar = Calendar.current
        let now = Date()
        
        guard let startDate = calendar.date(byAdding: .day, value: -daysRange, to: now),
              let endDate = calendar.date(byAdding: .day, value: daysRange, to: now) else {
            throw CalendarError.invalidDateRange
        }
        
        // 创建谓词
        let calendarsToFetch = calendars ?? self.calendars
        let predicate = eventStore.predicateForEvents(
            withStart: startDate,
            end: endDate,
            calendars: calendarsToFetch.isEmpty ? nil : calendarsToFetch
        )
        
        // 获取事件
        let fetchedEvents = eventStore.events(matching: predicate)
        events = fetchedEvents.sorted { $0.startDate < $1.startDate }
    }
    
    /// 获取指定日期范围的事件
    func fetchEvents(from startDate: Date, to endDate: Date, calendars: [EKCalendar]? = nil) async throws -> [EKEvent] {
        guard hasAccess else {
            throw CalendarError.noAccess
        }
        
        let calendarsToFetch = calendars ?? self.calendars
        let predicate = eventStore.predicateForEvents(
            withStart: startDate,
            end: endDate,
            calendars: calendarsToFetch.isEmpty ? nil : calendarsToFetch
        )
        
        return eventStore.events(matching: predicate).sorted { $0.startDate < $1.startDate }
    }
    
    /// 获取今天的事件
    func fetchTodayEvents(calendars: [EKCalendar]? = nil) async throws -> [EKEvent] {
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: Date())
        guard let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) else {
            throw CalendarError.invalidDateRange
        }
        
        return try await fetchEvents(from: startOfDay, to: endOfDay, calendars: calendars)
    }
    
    // MARK: - Event Details
    
    /// 获取事件详细信息
    func getEventDetails(_ event: EKEvent) -> EventDetails {
        return EventDetails(
            identifier: event.eventIdentifier,
            title: event.title,
            startDate: event.startDate,
            endDate: event.endDate,
            isAllDay: event.isAllDay,
            location: event.location,
            notes: event.notes,
            url: event.url,
            calendar: event.calendar.title,
            calendarColor: event.calendar.cgColor,
            hasAlarms: event.hasAlarms,
            hasRecurrenceRules: event.hasRecurrenceRules,
            attendees: event.attendees?.map { attendee in
                AttendeeInfo(
                    name: attendee.name ?? "",
                    email: attendee.url.absoluteString,
                    isCurrentUser: attendee.isCurrentUser,
                    participantStatus: attendee.participantStatus,
                    participantRole: attendee.participantRole
                )
            } ?? []
        )
    }
    
    // MARK: - Statistics
    
    /// 获取日历统计信息
    func getStatistics(for events: [EKEvent]) -> CalendarStatistics {
        let totalEvents = events.count
        let allDayEvents = events.filter { $0.isAllDay }.count
        let eventsWithLocation = events.filter { $0.location != nil && !$0.location!.isEmpty }.count
        let eventsWithNotes = events.filter { $0.notes != nil && !$0.notes!.isEmpty }.count
        let recurringEvents = events.filter { $0.hasRecurrenceRules }.count
        
        // 按日历分组统计
        let eventsByCalendar = Dictionary(grouping: events) { $0.calendar.title }
        let calendarCounts = eventsByCalendar.mapValues { $0.count }
        
        return CalendarStatistics(
            totalEvents: totalEvents,
            allDayEvents: allDayEvents,
            eventsWithLocation: eventsWithLocation,
            eventsWithNotes: eventsWithNotes,
            recurringEvents: recurringEvents,
            eventsByCalendar: calendarCounts
        )
    }
}

// MARK: - Models

/// 日历信息
struct CalendarInfo: Identifiable {
    let identifier: String
    let title: String
    let type: EKCalendarType
    let color: CGColor?
    let source: String
    let allowsContentModifications: Bool
    
    var id: String { identifier }
}

/// 事件详细信息
struct EventDetails: Identifiable {
    let identifier: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let location: String?
    let notes: String?
    let url: URL?
    let calendar: String
    let calendarColor: CGColor?
    let hasAlarms: Bool
    let hasRecurrenceRules: Bool
    let attendees: [AttendeeInfo]
    
    var id: String { identifier }
    
    var duration: TimeInterval {
        endDate.timeIntervalSince(startDate)
    }
    
    var durationString: String {
        let hours = Int(duration) / 3600
        let minutes = (Int(duration) % 3600) / 60
        
        if hours > 0 {
            return "\(hours)小时\(minutes)分钟"
        } else {
            return "\(minutes)分钟"
        }
    }
}

/// 参与者信息
struct AttendeeInfo {
    let name: String
    let email: String?
    let isCurrentUser: Bool
    let participantStatus: EKParticipantStatus
    let participantRole: EKParticipantRole
    
    var statusString: String {
        switch participantStatus {
        case .unknown: return "未知"
        case .pending: return "待定"
        case .accepted: return "已接受"
        case .declined: return "已拒绝"
        case .tentative: return "暂定"
        case .delegated: return "已委托"
        case .completed: return "已完成"
        case .inProcess: return "进行中"
        @unknown default: return "未知"
        }
    }
    
    var roleString: String {
        switch participantRole {
        case .unknown: return "未知"
        case .required: return "必需"
        case .optional: return "可选"
        case .chair: return "主持人"
        case .nonParticipant: return "非参与者"
        @unknown default: return "未知"
        }
    }
}

/// 日历统计信息
struct CalendarStatistics {
    let totalEvents: Int
    let allDayEvents: Int
    let eventsWithLocation: Int
    let eventsWithNotes: Int
    let recurringEvents: Int
    let eventsByCalendar: [String: Int]
}

// MARK: - Errors

enum CalendarError: LocalizedError, Identifiable {
    var id: String { localizedDescription }
    
    case noAccess
    case accessDenied
    case authorizationFailed(Error)
    case fetchFailed(Error)
    case invalidDateRange
    
    var errorDescription: String? {
        switch self {
        case .noAccess:
            return "没有日历访问权限"
        case .accessDenied:
            return "日历访问被拒绝"
        case .authorizationFailed(let error):
            return "授权失败: \(error.localizedDescription)"
        case .fetchFailed(let error):
            return "获取日历数据失败: \(error.localizedDescription)"
        case .invalidDateRange:
            return "无效的日期范围"
        }
    }
}
