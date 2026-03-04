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
    
    // MARK: - Selfhost Vault URL
    
    private let selfHostVaultURLKey = "selfhost_vault_url"
    private let selfHostLanURLKey = "selfhost_lan_url"
    private let selfHostTunnelURLKey = "selfhost_tunnel_url"
    
    // MARK: - Selfhost Password (Biometric Protected)
    
    private let selfHostPasswordKey = "selfhost_password_biometric"
    
    func saveSelfHostVaultURL(_ url: String) throws {
        try save(key: selfHostVaultURLKey, data: url.data(using: .utf8)!)
    }
    
    func getSelfHostVaultURL() -> String? {
        guard let data = try? load(key: selfHostVaultURLKey) else { return nil }
        return String(data: data, encoding: .utf8)
    }
    
    func deleteSelfHostVaultURL() throws {
        try delete(key: selfHostVaultURLKey)
    }
    
    func saveSelfHostLanURL(_ url: String) throws {
        try save(key: selfHostLanURLKey, data: url.data(using: .utf8)!)
    }
    
    func getSelfHostLanURL() -> String? {
        guard let data = try? load(key: selfHostLanURLKey) else { return nil }
        return String(data: data, encoding: .utf8)
    }
    
    func deleteSelfHostLanURL() throws {
        try delete(key: selfHostLanURLKey)
    }
    
    func saveSelfHostTunnelURL(_ url: String) throws {
        try save(key: selfHostTunnelURLKey, data: url.data(using: .utf8)!)
    }
    
    func getSelfHostTunnelURL() -> String? {
        guard let data = try? load(key: selfHostTunnelURLKey) else { return nil }
        return String(data: data, encoding: .utf8)
    }
    
    func deleteSelfHostTunnelURL() throws {
        try delete(key: selfHostTunnelURLKey)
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
    
    /// 保存密码（生物识别保护）
    func saveSelfHostPassword(_ password: String) throws {
        guard let data = password.data(using: .utf8) else {
            throw KeychainError.encodingFailed
        }
        try saveBiometricProtected(key: selfHostPasswordKey, data: data)
    }
    
    /// 读取密码（需要生物识别验证）
    func getSelfHostPassword() async throws -> String? {
        guard let data = try await loadBiometricProtected(key: selfHostPasswordKey) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
    
    /// 删除密码
    func deleteSelfHostPassword() throws {
        try delete(key: selfHostPasswordKey)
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
    
    /// 保存数据（生物识别保护）
    private func saveBiometricProtected(key: String, data: Data) throws {
        try? delete(key: key)
        
        let access = SecAccessControlCreateWithFlags(
            nil,
            kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
            .biometryCurrentSet,
            nil
        )
        
        guard let access = access else {
            throw KeychainError.biometricSetupFailed
        }
        
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecValueData as String: data,
            kSecAttrAccessControl as String: access
        ]
        
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.saveFailed(status)
        }
    }
    
    /// 读取数据（需要生物识别验证）
    private func loadBiometricProtected(key: String) async throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecUseOperationPrompt as String: "验证以访问已保存的密码"
        ]
        
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        
        if status == errSecItemNotFound { return nil }
        if status == errSecUserCanceled {
            throw KeychainError.userCanceled
        }
        guard status == errSecSuccess else {
            throw KeychainError.loadFailed(status)
        }
        
        return result as? Data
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
    case encodingFailed
    case biometricSetupFailed
    case userCanceled
}
