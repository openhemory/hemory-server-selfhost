//
//  Recording.swift
//  hearme Watch App
//
//  Recording data model
//

import Foundation

struct Recording: Identifiable, Codable {
    let id: UUID
    let fileName: String
    let duration: Int // in seconds
    let startTime: Date
    let fileSize: String
    var isSynced: Bool

    init(id: UUID = UUID(), fileName: String, duration: Int, startTime: Date, fileSize: String, isSynced: Bool = false) {
        self.id = id
        self.fileName = fileName
        self.duration = duration
        self.startTime = startTime
        self.fileSize = fileSize
        self.isSynced = isSynced
    }
    
    /// Extract the base name from fileName (without segment suffix and extension)
    /// e.g., "rec_20260122_143000.wav" -> "rec_20260122_143000"
    /// e.g., "rec_20260122_143000_01.wav" -> "rec_20260122_143000"
    var baseName: String {
        let nameWithoutExtension = fileName.replacingOccurrences(of: ".wav", with: "")
        // Check if ends with _XX pattern (segment suffix)
        let pattern = "_\\d{2}$"
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: nameWithoutExtension, range: NSRange(nameWithoutExtension.startIndex..., in: nameWithoutExtension)) {
            // Remove the segment suffix
            let endIndex = nameWithoutExtension.index(nameWithoutExtension.startIndex, offsetBy: match.range.location)
            return String(nameWithoutExtension[..<endIndex])
        }
        return nameWithoutExtension
    }
    
    /// Check if this is a segment (has _XX suffix)
    var isSegment: Bool {
        let nameWithoutExtension = fileName.replacingOccurrences(of: ".wav", with: "")
        let pattern = "_\\d{2}$"
        if let regex = try? NSRegularExpression(pattern: pattern) {
            return regex.firstMatch(in: nameWithoutExtension, range: NSRange(nameWithoutExtension.startIndex..., in: nameWithoutExtension)) != nil
        }
        return false
    }
    
    /// Get segment index (0 for main file, 1+ for segments)
    var segmentIndex: Int {
        let nameWithoutExtension = fileName.replacingOccurrences(of: ".wav", with: "")
        let pattern = "_(\\d{2})$"
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: nameWithoutExtension, range: NSRange(nameWithoutExtension.startIndex..., in: nameWithoutExtension)),
           let range = Range(match.range(at: 1), in: nameWithoutExtension) {
            return Int(nameWithoutExtension[range]) ?? 0
        }
        return 0
    }
}

/// A group of recordings that belong to the same session (main file + segments)
struct RecordingGroup: Identifiable {
    let id: String  // baseName as identifier
    let mainRecording: Recording
    var segments: [Recording]  // Sorted by segment index
    
    /// Total duration of all recordings in the group
    var totalDuration: Int {
        mainRecording.duration + segments.reduce(0) { $0 + $1.duration }
    }
    
    /// Total number of recordings (main + segments)
    var totalCount: Int {
        1 + segments.count
    }
    
    /// Check if all recordings in the group are synced
    var allSynced: Bool {
        mainRecording.isSynced && segments.allSatisfy { $0.isSynced }
    }
    
    /// All recordings in the group (main first, then segments)
    var allRecordings: [Recording] {
        [mainRecording] + segments
    }
}
