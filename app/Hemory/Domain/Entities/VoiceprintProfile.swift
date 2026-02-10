//
//  VoiceprintProfile.swift
//  Hemory
//
//  声纹档案实体
//

import Foundation

struct VoiceprintProfile: Codable, Identifiable {
    let id: String
    let voiceprintId: String
    var label: String
    var name: String?
    var gender: Gender?
    var description: String?
    var avatar: AvatarInfo?
    
    var sampleCount: Int
    var totalDurationSeconds: Int
    
    var status: ProfileStatus
    var cloudSynced: Bool
    
    let createdAt: Date
    var updatedAt: Date
    
    var localDirectory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory")
        let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
        return base.appendingPathComponent("users/\(dirName)/voiceprints/\(id)_\(name ?? "unknown")")
    }
}

enum Gender: String, Codable {
    case male = "he"
    case female = "her"
    case unknown
}

enum ProfileStatus: String, Codable {
    case active
    case disabled
    case deleted
}

struct AvatarInfo: Codable {
    var photo: String?
    var persona: PersonaType
    var customReference: String?
}

enum PersonaType: String, Codable {
    case maleElder = "male_elder"
    case maleLeader = "male_leader"
    case maleColleague = "male_colleague"
    case maleFriend = "male_friend"
    case maleYouth = "male_youth"
    case maleChild = "male_child"
    case femaleElder = "female_elder"
    case femaleLeader = "female_leader"
    case femaleColleague = "female_colleague"
    case femaleGirlfriend = "female_girlfriend"
    case femaleFriend = "female_friend"
    case femaleYouth = "female_youth"
    case femaleChild = "female_child"
    case neutral
}
