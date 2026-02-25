//
//  WatchKeychainService.swift
//  Hemory Watch App
//
//  Keychain 存储服务 — JWT access_token + refresh_token
//  安全存储认证 token，使用 kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
//

import Foundation
import Security

final class WatchKeychainService {
    static let shared = WatchKeychainService()
    
    private let service = "app.hemory.watch"
    private let accessTokenKey = "jwt_access_token"
    private let refreshTokenKey = "jwt_refresh_token"
    private let userKey = "user_data"
    private let vaultEndpointKey = "vault_endpoint"
    private let boundStateKey = "vault_bound_state"
    
    private init() {}
    
    // MARK: - Access Token
    
    func saveAccessToken(_ token: String) throws {
        try save(key: accessTokenKey, data: token.data(using: .utf8)!)
    }
    
    func getAccessToken() throws -> String? {
        guard let data = try load(key: accessTokenKey) else { return nil }
        return String(data: data, encoding: .utf8)
    }
    
    func deleteAccessToken() throws {
        try delete(key: accessTokenKey)
    }
    
    // MARK: - Refresh Token
    
    func saveRefreshToken(_ token: String) throws {
        try save(key: refreshTokenKey, data: token.data(using: .utf8)!)
    }
    
    func getRefreshToken() throws -> String? {
        guard let data = try load(key: refreshTokenKey) else { return nil }
        return String(data: data, encoding: .utf8)
    }
    
    func deleteRefreshToken() throws {
        try delete(key: refreshTokenKey)
    }
    
    // MARK: - User Data
    
    func saveUserData(_ user: WatchUser) throws {
        let data = try JSONEncoder().encode(user)
        try save(key: userKey, data: data)
    }
    
    func getUserData() throws -> WatchUser? {
        guard let data = try load(key: userKey) else { return nil }
        return try JSONDecoder().decode(WatchUser.self, from: data)
    }
    
    func deleteUserData() throws {
        try delete(key: userKey)
    }
    
    // MARK: - Vault Endpoint
    
    func saveVaultEndpoint(_ endpoint: String) throws {
        try save(key: vaultEndpointKey, data: endpoint.data(using: .utf8)!)
    }
    
    func getVaultEndpoint() throws -> String? {
        guard let data = try load(key: vaultEndpointKey) else { return nil }
        return String(data: data, encoding: .utf8)
    }
    
    func deleteVaultEndpoint() throws {
        try delete(key: vaultEndpointKey)
    }
    
    // MARK: - Bound State
    
    func saveBoundState(_ bound: Bool) throws {
        let data = Data([bound ? 1 : 0])
        try save(key: boundStateKey, data: data)
    }
    
    func getBoundState() throws -> Bool? {
        guard let data = try load(key: boundStateKey), !data.isEmpty else { return nil }
        return data[0] == 1
    }
    
    func deleteBoundState() throws {
        try delete(key: boundStateKey)
    }
    
    // MARK: - Clear All Auth Data
    
    func clearAllAuthData() throws {
        try deleteAccessToken()
        try deleteRefreshToken()
        try deleteUserData()
        try deleteVaultEndpoint()
        try deleteBoundState()
    }
    
    // MARK: - Private
    
    private func save(key: String, data: Data) throws {
        // 先删除已有的（幂等）
        try? delete(key: key)
        
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw WatchKeychainError.saveFailed(status)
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
            throw WatchKeychainError.loadFailed(status)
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
            throw WatchKeychainError.deleteFailed(status)
        }
    }
}

// MARK: - Watch User Model

struct WatchUser: Codable {
    let appleUserId: String
    let name: String?
    let email: String?
}

// MARK: - Errors

enum WatchKeychainError: Error {
    case saveFailed(OSStatus)
    case loadFailed(OSStatus)
    case deleteFailed(OSStatus)
}
