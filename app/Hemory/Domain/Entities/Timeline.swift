//
//  Timeline.swift
//  Hemory
//
//  时间线实体 - 映射到 Vault timeline JSON schema
//  所有时间以 UTC 存储，展示层负责转换为本地时区
//

import Foundation

struct DailyTimeline: Codable, Identifiable {
    let date: String
    let version: Int
    let updatedAt: Date?
    var segments: [TimelineSegment]
    
    var id: String { date }
    
    enum CodingKeys: String, CodingKey {
        case date
        case version
        case updatedAt = "updated_at"
        case segments
    }
}

struct TimelineSegment: Codable, Identifiable {
    let baseName: String
    let startTime: String       // ISO 8601 UTC or HH:mm:ss
    let endTime: String         // ISO 8601 UTC or HH:mm:ss
    let durationMs: Int
    let segmentCount: Int
    var convId: String?
    var status: SegmentStatus
    var effectiveDurationMs: Int?
    var silenceRatio: Double?
    var speakerCount: Int?
    var speakers: [String]?
    
    var id: String { baseName }
    
    enum CodingKeys: String, CodingKey {
        case baseName = "base_name"
        case startTime = "start_time"
        case endTime = "end_time"
        case durationMs = "duration_ms"
        case segmentCount = "segment_count"
        case convId = "conv_id"
        case status
        case effectiveDurationMs = "effective_duration_ms"
        case silenceRatio = "silence_ratio"
        case speakerCount = "speaker_count"
        case speakers
    }
    
    // MARK: - Parsed Date
    
    /// Parse start_time string to Date (supports ISO 8601 and HH:mm:ss)
    var startDate: Date {
        Self.parseTime(startTime) ?? Date.distantPast
    }
    
    /// Parse end_time string to Date
    var endDate: Date {
        Self.parseTime(endTime) ?? Date.distantPast
    }
    
    // MARK: - Local Time Helpers
    
    /// Start hour in local timezone (0-23)
    var localStartHour: Int {
        // For HH:mm:ss format, parse hour directly
        if startTime.count <= 8, let hour = Int(startTime.prefix(2)) {
            return hour
        }
        return Calendar.current.component(.hour, from: startDate)
    }
    
    /// Formatted start time in local timezone (HH:mm)
    var localStartTimeString: String {
        if startTime.count <= 8 {
            return String(startTime.prefix(5))
        }
        return Self.localTimeFormatter.string(from: startDate)
    }
    
    /// Formatted end time in local timezone (HH:mm)
    var localEndTimeString: String {
        if endTime.count <= 8 {
            return String(endTime.prefix(5))
        }
        return Self.localTimeFormatter.string(from: endDate)
    }
    
    /// Formatted start time with seconds (HH:mm:ss)
    var localStartTimeFullString: String {
        if startTime.count <= 8 {
            return startTime
        }
        return Self.localTimeFullFormatter.string(from: startDate)
    }
    
    /// Formatted end time with seconds (HH:mm:ss)
    var localEndTimeFullString: String {
        if endTime.count <= 8 {
            return endTime
        }
        return Self.localTimeFullFormatter.string(from: endDate)
    }
    
    // MARK: - Parsing
    
    private static func parseTime(_ str: String) -> Date? {
        if let d = iso8601WithFractional.date(from: str) { return d }
        if let d = iso8601Standard.date(from: str) { return d }
        // HH:mm:ss fallback — use today's date as base
        if str.count <= 8 {
            return timeOnlyFormatter.date(from: str)
        }
        return nil
    }
    
    private static let iso8601WithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    
    private static let iso8601Standard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    
    private static let timeOnlyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()
    
    // MARK: - Formatters (static, thread-safe)
    
    private static let localTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        f.timeZone = .current
        return f
    }()
    
    private static let localTimeFullFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        f.timeZone = .current
        return f
    }()
}

enum SegmentStatus: String, Codable {
    case uploaded
    case processed
    case failed
}

struct TimelineRangeSummary: Codable {
    let date: String
    let segmentCount: Int
    let totalDurationMs: Int
    
    enum CodingKeys: String, CodingKey {
        case date
        case segmentCount = "segment_count"
        case totalDurationMs = "total_duration_ms"
    }
}

// MARK: - JSON Encoding/Decoding Configuration

extension DailyTimeline {
    /// ISO 8601 formatter with fractional seconds support
    private static let iso8601WithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    
    private static let iso8601Standard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    
    /// Fallback formatter for HH:mm:ss (legacy timeline data without date)
    private static let timeOnlyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()
    
    static var jsonDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let str = try container.decode(String.self)
            if let date = iso8601WithFractional.date(from: str) {
                return date
            }
            if let date = iso8601Standard.date(from: str) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Cannot decode date: \(str)"
            )
        }
        return decoder
    }
    
    static var jsonEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}
