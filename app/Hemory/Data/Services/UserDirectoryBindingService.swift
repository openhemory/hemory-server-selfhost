//
//  UserDirectoryBindingService.swift
//  Hemory
//
//  用户目录绑定服务 — 管理 Apple User ID 与目录名的映射关系
//  第一个用户使用 "default" 目录，后续用户使用 hash
//

import Foundation
import CryptoKit

final class UserDirectoryBindingService {
    static let shared = UserDirectoryBindingService()
    
    private let fileManager = FileManager.default
    private let lock = NSLock()
    
    private var bindingFilePath: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory/user_bindings.json")
    }
    
    private var bindings: [String: String] = [:] // [appleUserId: directoryName]
    
    private init() {
        loadBindings()
    }
    
    // MARK: - Binding Management
    
    /// 获取用户的目录名（第一个用户返回 "default"，后续用户返回 hash）
    func getDirectoryName(for appleUserId: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        
        // 如果已有绑定，返回绑定的目录名
        if let existing = bindings[appleUserId] {
            return existing
        }
        
        // 如果是第一个用户（bindings 为空），使用 "default"
        if bindings.isEmpty {
            return "default"
        }
        
        // 后续用户使用 hash
        let digest = SHA256.hash(data: Data(appleUserId.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }
    
    /// 绑定用户到目录（登录时调用）
    func bindUser(_ appleUserId: String, to directoryName: String) {
        lock.lock()
        bindings[appleUserId] = directoryName
        lock.unlock()
        
        saveBindings()
    }
    
    /// 自动绑定：如果用户未绑定，自动分配目录名并绑定
    func autoBindUser(_ appleUserId: String) -> String {
        lock.lock()
        
        if let existing = bindings[appleUserId] {
            lock.unlock()
            return existing
        }
        
        let directoryName = getDirectoryNameLocked(for: appleUserId)
        bindings[appleUserId] = directoryName
        lock.unlock()
        
        saveBindings()
        return directoryName
    }
    
    /// 获取当前用户的目录名（从 Keychain 读取 Apple User ID）
    func getCurrentUserDirectory() -> String {
        if let appleUserId = KeychainService.shared.getLastAppleUserId() {
            return getDirectoryName(for: appleUserId)
        }
        // 未登录时使用 default（允许离线创建数据）
        return "default"
    }
    
    // MARK: - Private Helpers
    
    /// 内部方法：假设已持有锁
    private func getDirectoryNameLocked(for appleUserId: String) -> String {
        if let existing = bindings[appleUserId] {
            return existing
        }
        
        if bindings.isEmpty {
            return "default"
        }
        
        let digest = SHA256.hash(data: Data(appleUserId.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }
    
    // MARK: - Persistence
    
    private func loadBindings() {
        lock.lock()
        defer { lock.unlock() }
        
        guard fileManager.fileExists(atPath: bindingFilePath.path) else {
            return
        }
        
        do {
            let data = try Data(contentsOf: bindingFilePath)
            bindings = try JSONDecoder().decode([String: String].self, from: data)
        } catch {
            print("[UserDirectoryBinding] Failed to load bindings: \(error)")
        }
    }
    
    private func saveBindings() {
        lock.lock()
        let bindingsCopy = bindings
        lock.unlock()
        
        do {
            let dir = bindingFilePath.deletingLastPathComponent()
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(bindingsCopy)
            try data.write(to: bindingFilePath, options: .atomic)
        } catch {
            print("[UserDirectoryBinding] Failed to save bindings: \(error)")
        }
    }
}
