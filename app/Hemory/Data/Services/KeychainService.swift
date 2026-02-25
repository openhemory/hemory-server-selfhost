//
//  KeychainService.swift
//  Hemory
//
//  Keychain 存储服务 — JWT access_token + refresh_token + Apple User ID
//

import Foundation
import Security

final class KeychainService {
    static let shared = KeychainService()
    
    private let service = "app.hemory"
    private let accessTokenKey = "jwt_access_token"
    private let refreshTokenKey = "jwt_refresh_token"
    private let userKey = "user_data"
    private let lastAppleUserIdKey = "last_apple_user_id"
    private let vaultEndpointKey = "vault_endpoint"
    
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
    
    // MARK: - Apple User ID (persistent across launches)
    
    func saveLastAppleUserId(_ id: String) throws {
        try save(key: lastAppleUserIdKey, data: id.data(using: .utf8)!)
    }
    
    func getLastAppleUserId() -> String? {
        guard let data = try? load(key: lastAppleUserIdKey) else { return nil }
        return String(data: data, encoding: .utf8)
    }
    
    func deleteLastAppleUserId() throws {
        try delete(key: lastAppleUserIdKey)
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
    
    // MARK: - Vault Bound Status
    
    private let vaultBoundKey = "vault_bound"
    
    func saveVaultBound(_ bound: Bool) throws {
        let data = Data([bound ? 1 : 0])
        try save(key: vaultBoundKey, data: data)
    }
    
    func getVaultBound() -> Bool? {
        guard let data = try? load(key: vaultBoundKey), let byte = data.first else { return nil }
        return byte == 1
    }
    
    func deleteVaultBound() throws {
        try delete(key: vaultBoundKey)
    }
    
    // MARK: - Clear Auth Tokens (preserves user identity)
    
    /// 仅清空认证 token，保留 Apple User ID 和 user_data（用于离线模式）
    func clearAuthTokens() throws {
        try deleteAccessToken()
        try deleteRefreshToken()
    }
    
    // MARK: - Clear All Auth Data
    
    /// 清空所有认证数据，但保留 Apple User ID（用于离线模式用户识别）
    func clearAllAuthData() throws {
        try deleteAccessToken()
        try deleteRefreshToken()
        try deleteUserData()
        try deleteVaultEndpoint()
        try deleteVaultBound()
        // 注意：不清空 last_apple_user_id，保留用于离线模式下的用户识别
    }
    
    // MARK: - Private
    
    private func save(key: String, data: Data) throws {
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
