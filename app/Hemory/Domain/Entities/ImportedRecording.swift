//
//  ImportedRecording.swift
//  Hemory
//
//  导入录音的元数据模型 — 与 Watch App RecordingSessionMetadata 相同 JSON schema
//

import Foundation

struct ImportedSessionMetadata: Codable {
    let schemaVersion: Int
    let sessionId: String           // baseName (e.g., "20260226_140000")
    let sessionStartTime: Date
    var segments: [ImportedSegmentMetadata]
    var processingStatus: String?   // nil/"completed"=已完成, "pending"=待处理, "processing"=处理中, "failed"=失败
    var originalFileName: String?   // 用户导入的原始文件名（含扩展名）
    var source: String?             // "imported" or "recorded"
    
    init(sessionId: String, sessionStartTime: Date, segments: [ImportedSegmentMetadata] = [],
         processingStatus: String? = nil, originalFileName: String? = nil, source: String? = "imported") {
        self.schemaVersion = 1
        self.sessionId = sessionId
        self.sessionStartTime = sessionStartTime
        self.segments = segments
        self.processingStatus = processingStatus
        self.originalFileName = originalFileName
        self.source = source
    }
    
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

struct ImportedSegmentMetadata: Codable {
    let segmentIndex: Int           // 0=主文件, 1+=分段
    let fileName: String
    let createdAt: Date
    var duration: Int?              // 时长（秒）
    var fileSize: Int64?            // 文件大小（字节）
    var status: String              // "completed"
}
