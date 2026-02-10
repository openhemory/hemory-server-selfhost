//
//  LocalStorageService.swift
//  Hemory
//
//  本地存储服务 - Local-First 架构
//

import Foundation
import os.log

actor LocalStorageService {
    static let shared = LocalStorageService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "LocalStorage")
    private let fileManager = FileManager.default
    
    private var baseDirectory: URL {
        let hemoryRoot = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory")
        let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
        return hemoryRoot
            .appendingPathComponent("users")
            .appendingPathComponent(dirName)
    }
    
    private init() {
        Task { await setupDirectories() }
    }
    
    // MARK: - Setup
    
    private func setupDirectories() {
        let directories = [
            "conversations",
            "voiceprints",
            "cache",
            "temp"
        ]
        
        for dir in directories {
            let url = baseDirectory.appendingPathComponent(dir)
            try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
        logger.info("Storage directories initialized")
    }
    
    // MARK: - Conversation Storage
    
    func saveConversation(_ conversation: Conversation) async throws {
        let dir = conversation.localDirectory
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        
        let metaURL = dir.appendingPathComponent("meta.json")
        let data = try JSONEncoder().encode(conversation)
        try data.write(to: metaURL)
        
        logger.info("Saved conversation: \(conversation.id)")
    }
    
    func loadConversation(id: String, date: Date) async throws -> Conversation? {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy/MM/dd"
        dateFormatter.timeZone = TimeZone(identifier: "UTC")
        let datePath = dateFormatter.string(from: date)
        
        let conversationsDir = baseDirectory.appendingPathComponent("conversations/\(datePath)")
        
        guard let contents = try? fileManager.contentsOfDirectory(at: conversationsDir, includingPropertiesForKeys: nil) else {
            return nil
        }
        
        for dir in contents where dir.lastPathComponent.contains(id) {
            let metaURL = dir.appendingPathComponent("meta.json")
            if let data = try? Data(contentsOf: metaURL) {
                return try JSONDecoder().decode(Conversation.self, from: data)
            }
        }
        return nil
    }
    
    func listConversations(for date: Date) async -> [Conversation] {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy/MM/dd"
        dateFormatter.timeZone = TimeZone(identifier: "UTC")
        let datePath = dateFormatter.string(from: date)
        
        let conversationsDir = baseDirectory.appendingPathComponent("conversations/\(datePath)")
        
        guard let contents = try? fileManager.contentsOfDirectory(at: conversationsDir, includingPropertiesForKeys: nil) else {
            return []
        }
        
        var conversations: [Conversation] = []
        for dir in contents {
            let metaURL = dir.appendingPathComponent("meta.json")
            if let data = try? Data(contentsOf: metaURL),
               let conversation = try? JSONDecoder().decode(Conversation.self, from: data) {
                conversations.append(conversation)
            }
        }
        return conversations.sorted { $0.createdAt > $1.createdAt }
    }
    
    // MARK: - Audio File Management
    
    func moveAudioToConversation(from tempURL: URL, conversation: Conversation, segmentType: String) async throws -> URL {
        let dir = conversation.localDirectory
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        
        let destURL = dir.appendingPathComponent("\(segmentType).m4a")
        
        if fileManager.fileExists(atPath: destURL.path) {
            try fileManager.removeItem(at: destURL)
        }
        try fileManager.moveItem(at: tempURL, to: destURL)
        
        return destURL
    }
    
    // MARK: - Voiceprint Storage
    
    func saveVoiceprintProfile(_ profile: VoiceprintProfile) async throws {
        let dir = profile.localDirectory
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        
        let metaURL = dir.appendingPathComponent("meta.json")
        let data = try JSONEncoder().encode(profile)
        try data.write(to: metaURL)
    }
    
    func listVoiceprintProfiles() async -> [VoiceprintProfile] {
        let voiceprintsDir = baseDirectory.appendingPathComponent("voiceprints")
        
        guard let contents = try? fileManager.contentsOfDirectory(at: voiceprintsDir, includingPropertiesForKeys: nil) else {
            return []
        }
        
        var profiles: [VoiceprintProfile] = []
        for dir in contents {
            let metaURL = dir.appendingPathComponent("meta.json")
            if let data = try? Data(contentsOf: metaURL),
               let profile = try? JSONDecoder().decode(VoiceprintProfile.self, from: data) {
                profiles.append(profile)
            }
        }
        return profiles
    }
    
    // MARK: - Cleanup
    
    func cleanupTempFiles() async {
        let tempDir = baseDirectory.appendingPathComponent("temp")
        try? fileManager.removeItem(at: tempDir)
        try? fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }
}
