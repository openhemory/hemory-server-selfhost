//
//  RecordingSchedule.swift
//  Hemory
//
//  录音调度规则数据模型 — iPhone 和 Watch 共享
//

import Foundation

// MARK: - RecordingSchedule

struct RecordingSchedule: Codable, Equatable {
    var enabled: Bool
    var repeatMode: RepeatMode
    var timeSlot1: TimeSlot
    var timeSlot2: TimeSlot?
    
    static let defaultSchedule = RecordingSchedule(
        enabled: false,
        repeatMode: .weekdays,
        timeSlot1: TimeSlot(startHour: 9, startMinute: 0, endHour: 12, endMinute: 0),
        timeSlot2: TimeSlot(startHour: 13, startMinute: 0, endHour: 18, endMinute: 0)
    )
    
    static let userDefaultsKey = "recordingSchedule"
}

// MARK: - RepeatMode

enum RepeatMode: String, Codable, CaseIterable {
    case daily      // 每天
    case weekdays   // 周一至周五
    
    var displayName: String {
        switch self {
        case .daily: return "Every Day"
        case .weekdays: return "Weekdays"
        }
    }
}

// MARK: - TimeSlot

struct TimeSlot: Codable, Equatable {
    var startHour: Int      // 0-23
    var startMinute: Int    // 0-59
    var endHour: Int        // 0-23
    var endMinute: Int      // 0-59
    
    var startTotalMinutes: Int { startHour * 60 + startMinute }
    var endTotalMinutes: Int { endHour * 60 + endMinute }
    
    var isValid: Bool {
        guard (0...23).contains(startHour), (0...59).contains(startMinute),
              (0...23).contains(endHour), (0...59).contains(endMinute) else { return false }
        return startTotalMinutes < endTotalMinutes
    }
    
    var displayString: String {
        String(format: "%02d:%02d-%02d:%02d", startHour, startMinute, endHour, endMinute)
    }
    
    /// 检查给定时间是否在此时段内
    func contains(hour: Int, minute: Int) -> Bool {
        let totalMinutes = hour * 60 + minute
        return totalMinutes >= startTotalMinutes && totalMinutes < endTotalMinutes
    }
}

// MARK: - Validation

extension RecordingSchedule {
    
    /// 校验规则：开始 < 结束、两时段不重叠、间隔 ≥ 1 分钟
    var validationError: String? {
        guard timeSlot1.isValid else {
            return "Time slot 1: start must be before end"
        }
        
        if let slot2 = timeSlot2 {
            guard slot2.isValid else {
                return "Time slot 2: start must be before end"
            }
            
            // 确保两个时段不重叠且间隔 ≥ 1 分钟
            let (earlier, later) = timeSlot1.startTotalMinutes < slot2.startTotalMinutes
                ? (timeSlot1, slot2) : (slot2, timeSlot1)
            
            if later.startTotalMinutes - earlier.endTotalMinutes < 1 {
                return "Time slots must not overlap and need at least 1 minute gap"
            }
        }
        
        return nil
    }
    
    var isValid: Bool { validationError == nil }
}

// MARK: - Schedule Query

extension RecordingSchedule {
    
    /// 判断当前是否在活跃时段内
    func isInActiveSlot(at date: Date = Date()) -> (active: Bool, slotIndex: Int?) {
        guard enabled, shouldActivateToday(at: date) else {
            return (false, nil)
        }
        
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        
        if timeSlot1.contains(hour: hour, minute: minute) {
            return (true, 0)
        }
        
        if let slot2 = timeSlot2, slot2.contains(hour: hour, minute: minute) {
            return (true, 1)
        }
        
        return (false, nil)
    }
    
    /// 根据 repeatMode 判断今天是否生效
    func shouldActivateToday(at date: Date = Date()) -> Bool {
        switch repeatMode {
        case .daily:
            return true
        case .weekdays:
            let weekday = Calendar.current.component(.weekday, from: date)
            // weekday: 1=Sunday, 2=Monday, ..., 6=Friday, 7=Saturday
            return (2...6).contains(weekday)
        }
    }
    
    /// 获取下一个触发时间点（开始或结束）
    func nextTriggerDate(after date: Date = Date()) -> (date: Date, action: String, slotIndex: Int)? {
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        let currentMinutes = hour * 60 + minute
        
        // 收集所有时间点
        var triggers: [(minutes: Int, action: String, slotIndex: Int)] = [
            (timeSlot1.startTotalMinutes, "start", 0),
            (timeSlot1.endTotalMinutes, "stop", 0)
        ]
        if let slot2 = timeSlot2 {
            triggers.append((slot2.startTotalMinutes, "start", 1))
            triggers.append((slot2.endTotalMinutes, "stop", 1))
        }
        triggers.sort { $0.minutes < $1.minutes }
        
        // 如果今天是生效日，找今天剩余的下一个触发点
        if shouldActivateToday(at: date),
           let next = triggers.first(where: { $0.minutes > currentMinutes }) {
            var components = calendar.dateComponents([.year, .month, .day], from: date)
            components.hour = next.minutes / 60
            components.minute = next.minutes % 60
            components.second = 0
            if let triggerDate = calendar.date(from: components) {
                return (triggerDate, next.action, next.slotIndex)
            }
        }
        
        // 找下一个生效日的第一个触发点（最多查 7 天，跳过非生效日）
        if let first = triggers.first {
            for dayOffset in 1...7 {
                guard let futureDate = calendar.date(byAdding: .day, value: dayOffset, to: date) else { continue }
                guard shouldActivateToday(at: futureDate) else { continue }
                var components = calendar.dateComponents([.year, .month, .day], from: futureDate)
                components.hour = first.minutes / 60
                components.minute = first.minutes % 60
                components.second = 0
                if let triggerDate = calendar.date(from: components) {
                    return (triggerDate, first.action, first.slotIndex)
                }
            }
        }
        
        return nil
    }
}

// MARK: - UserDefaults Persistence

extension RecordingSchedule {
    
    static func load() -> RecordingSchedule? {
        guard let data = UserDefaults.standard.data(forKey: userDefaultsKey) else { return nil }
        return try? JSONDecoder().decode(RecordingSchedule.self, from: data)
    }
    
    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.userDefaultsKey)
    }
}

// MARK: - Display Helpers

extension RecordingSchedule {
    
    /// 摘要文本，如 "Weekdays 09:00-12:00, 13:00-18:00"
    var summaryText: String {
        guard enabled else { return "Off" }
        var parts = [repeatMode.displayName, timeSlot1.displayString]
        if let slot2 = timeSlot2 {
            parts.append(slot2.displayString)
        }
        return parts.joined(separator: " ")
    }
}
