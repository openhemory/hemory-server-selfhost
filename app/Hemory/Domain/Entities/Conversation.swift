//
//  Conversation.swift
//  Hemory
//
//  会话实体 - 映射到 conversations/{YYYY}/{MM}/{DD}/session_{YYYYMMDD_HHmmss}_{id}/
//

import Foundation

struct Conversation: Codable, Identifiable {
    let id: String
    let createdAt: Date
    var updatedAt: Date
    let durationSeconds: Int
    var status: ConversationStatus
    let language: String
    
    // 文件路径
    var audioFiles: [String]
    var transcriptFile: String?
    var summaryFile: String?
    
    // 关联数据
    var schedule: ScheduleLink?
    var speakers: [SpeakerMapping]
    var tags: [String]
    
    // 同步状态
    var cloudSynced: Bool
    var cloudPath: String?
    
    // 计算属性 - 使用 session_{YYYYMMDD_HHmmss}_{id} 格式，兼容 iCloud 同步
    var localDirectory: URL {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy/MM/dd"
        dateFormatter.timeZone = TimeZone(identifier: "UTC")
        let datePath = dateFormatter.string(from: createdAt)
        
        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "yyyyMMdd_HHmmss"
        timeFormatter.timeZone = TimeZone(identifier: "UTC")
        let sessionDir = "session_\(timeFormatter.string(from: createdAt))_\(id)"
        
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory")
        let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
        return base.appendingPathComponent("users/\(dirName)/conversations/\(datePath)/\(sessionDir)")
    }
}

enum ConversationStatus: String, Codable {
    case created
    case uploading
    case transcribing
    case completed
    case failed
}

struct ScheduleLink: Codable {
    var linkedEventId: String?
    var title: String
    var attendees: [String]?
    var category: String?
    var startTime: Date
    var endTime: Date
}

struct SpeakerMapping: Codable {
    let label: String
    var voiceprintId: String?
    var name: String?
}
