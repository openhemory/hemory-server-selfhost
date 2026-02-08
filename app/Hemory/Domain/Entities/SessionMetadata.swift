//
//  SessionMetadata.swift
//  Hemory
//
//  会话元数据模型 - meta.json 的 Swift 表示
//

import Foundation

struct SessionMetadata: Codable, Identifiable {
    let sessionId: String
    let createdAt: Date
    var duration: Int
    var title: String?
    var tags: [String]
    var syncStatus: SyncStatus
    let deviceSource: String
    var language: String
    
    // 关联数据
    var speakers: [SpeakerInfo]
    var scheduleLink: ScheduleInfo?
    
    // 文件引用
    var audioFiles: [String]
    var transcriptFile: String?
    var summaryFile: String?
    
    // 冲突元数据（为 CRDT 迁移预留）
    var conflictMetadata: ConflictMetadata?
    
    var id: String { sessionId }
    
    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case createdAt = "created_at"
        case duration
        case title
        case tags
        case syncStatus = "sync_status"
        case deviceSource = "device_source"
        case language
        case speakers
        case scheduleLink = "schedule_link"
        case audioFiles = "audio_files"
        case transcriptFile = "transcript_file"
        case summaryFile = "summary_file"
        case conflictMetadata = "conflict_metadata"
    }
}

// MARK: - Sync Status

enum SyncStatus: String, Codable {
    case localOnly = "local_only"
    case syncing = "syncing"
    case synced = "synced"
    case conflict = "conflict"
}

// MARK: - Speaker Info

struct SpeakerInfo: Codable {
    let label: String
    var voiceprintId: String?
    var name: String?
    
    enum CodingKeys: String, CodingKey {
        case label
        case voiceprintId = "voiceprint_id"
        case name
    }
}

// MARK: - Schedule Info

struct ScheduleInfo: Codable {
    var eventId: String?
    var title: String
    var attendees: [String]?
    var category: String?
    var startTime: Date
    var endTime: Date
    
    enum CodingKeys: String, CodingKey {
        case eventId = "event_id"
        case title
        case attendees
        case category
        case startTime = "start_time"
        case endTime = "end_time"
    }
}

// MARK: - Conflict Metadata (为 CRDT 预留)

struct ConflictMetadata: Codable {
    var lastModifiedAt: Date
    var lastModifiedDevice: String
    var conflictDetectedAt: Date?
    var conflictingVersions: [String]?
    
    enum CodingKeys: String, CodingKey {
        case lastModifiedAt = "last_modified_at"
        case lastModifiedDevice = "last_modified_device"
        case conflictDetectedAt = "conflict_detected_at"
        case conflictingVersions = "conflicting_versions"
    }
}

// MARK: - Convenience Initializers

extension SessionMetadata {
    init(sessionId: String, createdAt: Date, deviceSource: String, language: String = "zh-CN") {
        self.sessionId = sessionId
        self.createdAt = createdAt
        self.duration = 0
        self.title = nil
        self.tags = []
        self.syncStatus = .localOnly
        self.deviceSource = deviceSource
        self.language = language
        self.speakers = []
        self.scheduleLink = nil
        self.audioFiles = []
        self.transcriptFile = nil
        self.summaryFile = nil
        self.conflictMetadata = nil
    }
}

// MARK: - JSON Encoding/Decoding Configuration

extension SessionMetadata {
    static var jsonEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
    
    static var jsonDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
