//
//  KeychainService.swift
//  Hemory
//
//  Keychain 存储服务
//

import Foundation
import Security

final class KeychainService {
    static let shared = KeychainService()
    
    private let service = "app.hemory"
    private let tokenKey = "auth_token"
    private let userKey = "user_data"
    
    private init() {}
    
    // MARK: - Token
    
    func saveToken(_ token: String) throws {
        try save(key: tokenKey, data: token.data(using: .utf8)!)
    }
    
    func getToken() throws -> String? {
        guard let data = try load(key: tokenKey) else { return nil }
        return String(data: data, encoding: .utf8)
    }
    
    func deleteToken() throws {
        try delete(key: tokenKey)
    }
    
    // MARK: - User Data
    
    func saveUserData(_ user: User) throws {
        let data = try JSONEncoder().encode(user)
        try save(key: userKey, data: data)
    }
    
    func getUserData() throws -> User? {
        guard let data = try load(key: userKey) else { return nil }
        return try JSONDecoder().decode(User.self, from: data)
    }
    
    func deleteUserData() throws {
        try delete(key: userKey)
    }
    
    // MARK: - Private
    
    private func save(key: String, data: Data) throws {
        try? delete(key: key)
        
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecValueData as String: data
        ]
        
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.saveFailed(status)
        }
    }
    
    private func load(key: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true
        ]
        
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw KeychainError.loadFailed(status)
        }
        
        return result as? Data
    }
    
    private func delete(key: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.deleteFailed(status)
        }
    }
}

enum KeychainError: Error {
    case saveFailed(OSStatus)
    case loadFailed(OSStatus)
    case deleteFailed(OSStatus)
}
