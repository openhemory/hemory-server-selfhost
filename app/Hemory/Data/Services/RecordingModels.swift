//
//  RecordingModels.swift
//  Hemory
//
//  录音数据模型（iOS 端，与 Watch App Recording.swift 模型一致）
//

import Foundation

// MARK: - Schema Version

let iPhoneRecordingMetadataSchemaVersion: Int = 1

// MARK: - 录音模型

struct iPhoneRecording: Identifiable, Codable {
    let id: UUID
    let fileName: String
    let createdAt: Date
    let duration: TimeInterval
    let sampleRate: Int
    let bitRate: Int
    let codec: String
    let channels: Int
    let fileSize: Int64
    let crc32: UInt32?
    var uploadStatus: iPhoneUploadStatus
    let schemaVersion: Int
    
    var formattedDuration: String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
    
    var formattedFileSize: String {
        if fileSize < 1024 {
            return "\(fileSize) B"
        } else if fileSize < 1024 * 1024 {
            return String(format: "%.1f KB", Double(fileSize) / 1024.0)
        } else {
            return String(format: "%.1f MB", Double(fileSize) / (1024.0 * 1024.0))
        }
    }
    
    var baseName: String {
        let nameWithoutExtension = fileName.replacingOccurrences(of: ".aac", with: "")
            .replacingOccurrences(of: ".m4a", with: "")
        if nameWithoutExtension.count >= 3 {
            let lastThree = nameWithoutExtension.suffix(3)
            if lastThree.first == "_",
               let secondChar = lastThree.dropFirst().first,
               let thirdChar = lastThree.last,
               secondChar.isNumber && thirdChar.isNumber {
                return String(nameWithoutExtension.dropLast(3))
            }
        }
        return nameWithoutExtension
    }
    
    var isSegment: Bool {
        let nameWithoutExtension = fileName.replacingOccurrences(of: ".aac", with: "")
            .replacingOccurrences(of: ".m4a", with: "")
        if nameWithoutExtension.count >= 3 {
            let lastThree = nameWithoutExtension.suffix(3)
            return lastThree.first == "_" && lastThree.dropFirst().allSatisfy { $0.isNumber }
        }
        return false
    }
    
    var segmentIndex: Int {
        let nameWithoutExtension = fileName.replacingOccurrences(of: ".aac", with: "")
            .replacingOccurrences(of: ".m4a", with: "")
        if nameWithoutExtension.count >= 3 {
            let lastThree = nameWithoutExtension.suffix(3)
            if lastThree.first == "_", let index = Int(lastThree.dropFirst()) {
                return index
            }
        }
        return 0
    }
    
    init(
        id: UUID = UUID(),
        fileName: String,
        createdAt: Date = Date(),
        duration: TimeInterval,
        sampleRate: Int = 16000,
        bitRate: Int = 48000,
        codec: String = "aac-lc-adts",
        channels: Int = 1,
        fileSize: Int64,
        crc32: UInt32?,
        uploadStatus: iPhoneUploadStatus = .pending
    ) {
        self.id = id
        self.fileName = fileName
        self.createdAt = createdAt
        self.duration = duration
        self.sampleRate = sampleRate
        self.bitRate = bitRate
        self.codec = codec
        self.channels = channels
        self.fileSize = fileSize
        self.crc32 = crc32
        self.uploadStatus = uploadStatus
        self.schemaVersion = iPhoneRecordingMetadataSchemaVersion
    }
    
    static func generateFileName(from date: Date = Date(), segmentIndex: Int = 0) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let baseName = formatter.string(from: date)
        if segmentIndex == 0 {
            return "\(baseName).aac"
        } else {
            return "\(baseName)_\(String(format: "%02d", segmentIndex)).aac"
        }
    }
    
    static func generateSegmentFileName(baseName: String, segmentIndex: Int) -> String {
        if segmentIndex == 0 {
            return "\(baseName).aac"
        } else {
            return "\(baseName)_\(String(format: "%02d", segmentIndex)).aac"
        }
    }
}

// MARK: - Upload Status

enum iPhoneUploadStatus: String, Codable {
    case pending
    case uploaded
    case failed
}

// MARK: - Session Metadata

struct iPhoneRecordingSessionMetadata: Codable {
    let schemaVersion: Int
    let sessionId: String
    let sessionStartTime: Date
    var segments: [iPhoneSegmentMetadata]
    var source: String?
    
    static let currentSchemaVersion = 1
    
    init(sessionId: String, sessionStartTime: Date, segments: [iPhoneSegmentMetadata] = []) {
        self.schemaVersion = Self.currentSchemaVersion
        self.sessionId = sessionId
        self.sessionStartTime = sessionStartTime
        self.segments = segments
        self.source = "recorded"
    }
}

struct iPhoneSegmentMetadata: Codable {
    let segmentIndex: Int
    let fileName: String
    let createdAt: Date
    var duration: Int?
    var fileSize: Int64?
    var status: iPhoneSegmentStatus
    
    enum iPhoneSegmentStatus: String, Codable {
        case recording
        case completed
        case interrupted
    }
}
