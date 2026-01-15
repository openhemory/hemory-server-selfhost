//
//  Conversation.swift
//  Hemory
//
//  会话实体 - 映射到 conversations/{date}/{session_id}/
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
    
    // 计算属性
    var localDirectory: URL {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy/MM/dd"
        let datePath = dateFormatter.string(from: createdAt)
        
        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
        let sessionDir = "\(timeFormatter.string(from: createdAt))_\(id)"
        
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory/conversations/\(datePath)/\(sessionDir)")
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
