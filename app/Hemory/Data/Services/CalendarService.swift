//
//  CalendarService.swift
//  Hemory
//
//  EventKit 日历读取服务 — 授权、查询当日事件、内存缓存、日历分类选择持久化
//

import Foundation
import EventKit
import os.log

actor CalendarService {
    static let shared = CalendarService()
    
    private let eventStore = EKEventStore()
    private let logger = Logger(subsystem: "app.hemory", category: "Calendar")
    private var cache: [String: [CalendarEvent]] = [:]
    
    // MARK: - Authorization
    
    var isAuthorized: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }
    
    func requestAuthorization() async throws {
        let status = EKEventStore.authorizationStatus(for: .event)
        guard status != .fullAccess else { return }
        let granted = try await eventStore.requestFullAccessToEvents()
        logger.info("📅 Calendar authorization: \(granted ? "granted" : "denied")")
    }
    
    // MARK: - Selected Calendars (UserDefaults)
    
    var selectedCalendarIDs: Set<String> {
        let ids = UserDefaults.standard.stringArray(forKey: "calendar.selectedIDs") ?? []
        return Set(ids)
    }
    
    func setSelectedCalendarIDs(_ ids: Set<String>) {
        UserDefaults.standard.set(Array(ids), forKey: "calendar.selectedIDs")
        cache.removeAll()
    }
    
    func availableCalendars() -> [EKCalendar] {
        eventStore.calendars(for: .event)
    }
    
    // MARK: - Query Events
    
    func loadEvents(for dateString: String, forceRefresh: Bool = false) async -> [CalendarEvent] {
        if !forceRefresh, let cached = cache[dateString] {
            return cached
        }
        
        guard isAuthorized else { return [] }
        
        let selected = selectedCalendarIDs
        guard !selected.isEmpty else { return [] }
        
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = .current
        
        guard let date = formatter.date(from: dateString) else { return [] }
        let cal = Calendar.current
        guard let dayStart = cal.date(bySettingHour: 0, minute: 0, second: 0, of: date),
              let dayEnd = cal.date(bySettingHour: 23, minute: 59, second: 59, of: date) else { return [] }
        
        let calendars = eventStore.calendars(for: .event).filter { selected.contains($0.calendarIdentifier) }
        guard !calendars.isEmpty else { return [] }
        
        let predicate = eventStore.predicateForEvents(withStart: dayStart, end: dayEnd, calendars: calendars)
        let ekEvents = eventStore.events(matching: predicate)
        
        let events = ekEvents.map { ek -> CalendarEvent in
            let clampedStart: Date
            let clampedEnd: Date
            
            if ek.isAllDay {
                clampedStart = dayStart
                clampedEnd = dayEnd
            } else {
                clampedStart = max(ek.startDate, dayStart)
                clampedEnd = min(ek.endDate, dayEnd)
            }
            
            return CalendarEvent(
                id: ek.eventIdentifier,
                title: ek.title ?? "",
                startDate: clampedStart,
                endDate: clampedEnd,
                calendarTitle: ek.calendar.title,
                isAllDay: ek.isAllDay
            )
        }.sorted { $0.startDate < $1.startDate }
        
        cache[dateString] = events
        logger.info("📅 Loaded \(events.count) events for \(dateString)")
        return events
    }
    
    // MARK: - Cache
    
    func clearCache(for dateString: String? = nil) {
        if let dateString {
            cache.removeValue(forKey: dateString)
        } else {
            cache.removeAll()
        }
    }
}
