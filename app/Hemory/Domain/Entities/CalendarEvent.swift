//
//  CalendarEvent.swift
//  Hemory
//
//  日历事件实体 - EventKit 查询结果的 Swift 表示
//

import Foundation

struct CalendarEvent: Identifiable {
    let id: String          // EKEvent.eventIdentifier
    let title: String
    let startDate: Date
    let endDate: Date
    let calendarTitle: String
    let isAllDay: Bool
}
