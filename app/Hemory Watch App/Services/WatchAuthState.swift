//
//  WatchAuthState.swift
//  Hemory Watch App
//
//  Watch 认证状态管理 — 三层认证模型
//  Tier 1: 录音无需认证
//  Tier 2: 查看隐私数据需 Apple 登录 (isAppleLoggedIn)
//  Tier 3: 云端 API 需 token 验证 (hasValidToken)
//

import SwiftUI
import Combine
import WatchConnectivity

@MainActor
class WatchAuthState: ObservableObject {
    /// Tier 2: 是否已建立用户身份（Keychain 中有 user_data）
    /// 包括 Watch 本地 Apple Sign-In 或 iPhone 同步的身份数据
    @Published var isAppleLoggedIn: Bool = false
    
    /// Tier 3: 是否有有效的 access token
    @Published var hasValidToken: Bool = false
    
    /// 是否需要显示登录 sheet
    @Published var showAuthSheet: Bool = false
    
    /// 登录 sheet 的提示文字
    @Published var authPromptText: String = "登录以查看您的录音"
    
    /// 是否仅本地验证（不调用后端 API）
    @Published var authLocalOnly: Bool = false
    
    /// Vault 绑定状态（nil = 未知，true = 已绑定，false = 未绑定）
    @Published var vaultBound: Bool? = nil
    
    /// 当前用户信息
    var currentUser: WatchUser? {
        try? WatchKeychainService.shared.getUserData()
    }
    
    private var cancellables = Set<AnyCancellable>()
    
    init() {
        Task {
            await refreshAuthStatus()
            // 启动时如果有 refresh token，静默刷新 access token
            await silentRefreshTokenIfNeeded()
        }
        
        // 监听 iPhone 同步 token 的通知
        NotificationCenter.default.publisher(for: .watchAuthTokensSynced)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let self = self,
                      let userInfo = notification.userInfo else { return }
                let accessToken = userInfo["accessToken"] as? String
                let refreshToken = userInfo["refreshToken"] as? String
                let userId = userInfo["userId"] as? String
                let vaultEndpoint = userInfo["vaultEndpoint"] as? String
                let bound = userInfo["bound"] as? Bool

                // 有 token 时走完整同步；仅 bound 变化时直接更新绑定状态
                if let accessToken, let refreshToken {
                    Task {
                        await self.handleTokenSync(
                            accessToken: accessToken,
                            refreshToken: refreshToken,
                            userId: userId,
                            vaultEndpoint: vaultEndpoint,
                            bound: bound
                        )
                    }
                } else if let bound {
                    self.vaultBound = bound
                }
            }
            .store(in: &cancellables)
        
        // 监听 iPhone 发来的退出登录通知
        NotificationCenter.default.publisher(for: .iPhoneRequestedSignOut)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self = self else { return }
                Task {
                    await self.signOutFromiPhone()
                }
            }
            .store(in: &cancellables)
    }
    
    /// 刷新认证状态
    func refreshAuthStatus() async {
        let appleLoggedIn = await WatchAuthManager.shared.isAppleLoggedIn()
        let validToken = await WatchAuthManager.shared.hasValidToken()
        let bound = await WatchAuthManager.shared.isBound
        
        let wasLoggedOut = !isAppleLoggedIn && !hasValidToken
        
        isAppleLoggedIn = appleLoggedIn
        hasValidToken = validToken
        // 只在有明确信息时更新绑定状态（nil = 未知，不覆盖）
        if let bound {
            vaultBound = bound
        }
        
        // 登录成功后自动同步上传状态
        if wasLoggedOut && validToken {
            Task {
                await VaultUploader.shared.syncUploadStatus()
            }
        }
    }
    
    /// 启动时静默刷新 token（如果有 refresh token 但 access token 过期）
    private func silentRefreshTokenIfNeeded() async {
        // 如果已有有效 token，无需刷新
        if await WatchAuthManager.shared.hasValidToken() {
            return
        }
        
        // 如果有 refresh token，尝试静默刷新
        if await WatchAuthManager.shared.isAuthenticated() {
            do {
                _ = try await WatchAuthManager.shared.ensureValidToken()
                await refreshAuthStatus()
                LogManager.shared.info(.app, "Silent token refresh succeeded on startup")
            } catch {
                LogManager.shared.warning(.app, "Silent token refresh failed on startup: \(error)")
            }
        }
    }
    
    // MARK: - Tier Checks
    
    /// Tier 2 检查：查看隐私数据前调用
    /// 如果未建立用户身份，弹出登录 sheet（仅本地验证，不调后端）
    /// 注：iPhone 同步 token 时会自动补写身份数据，无需 Watch 单独登录
    /// - Returns: true 如果已建立身份，false 如果需要登录
    func requireAppleLogin(prompt: String = "登录以查看您的录音") -> Bool {
        if isAppleLoggedIn { return true }
        authPromptText = prompt
        authLocalOnly = true  // Tier 2: 仅本地验证
        showAuthSheet = true
        return false
    }
    
    /// Tier 2 检查（带 token 刷新）：进入隐私界面时调用
    /// 如果未建立用户身份，弹出登录 sheet；如果已登录，顺便刷新 token
    /// - Returns: true 如果已建立身份，false 如果需要登录
    func requireAppleLoginAndRefreshToken(prompt: String = "登录以查看您的录音") -> Bool {
        if !isAppleLoggedIn {
            authPromptText = prompt
            authLocalOnly = true  // Tier 2: 仅本地验证
            showAuthSheet = true
            return false
        }
        
        // 已登录，顺便刷新 token（静默，不阻塞 UI）
        Task {
            if await WatchAuthManager.shared.isAuthenticated() {
                do {
                    _ = try await WatchAuthManager.shared.ensureValidToken()
                    await refreshAuthStatus()
                    LogManager.shared.info(.app, "Token refreshed when entering privacy view")
                } catch {
                    LogManager.shared.warning(.app, "Token refresh failed when entering privacy view: \(error)")
                }
            }
        }
        
        return true
    }
    
    /// Tier 3 检查：访问云端 API 前调用
    /// 如果无有效 token，弹出登录 sheet（完整登录，调用后端）
    /// - Returns: true 如果有有效 token，false 如果需要登录
    func requireValidToken(prompt: String = "登录以访问云端功能") -> Bool {
        if hasValidToken { return true }
        authPromptText = prompt
        authLocalOnly = false  // Tier 3: 完整登录
        showAuthSheet = true
        return false
    }
    
    /// 登出（Watch 发起，通知 iPhone）
    func signOut() async {
        await WatchAuthManager.shared.signOut()
        isAppleLoggedIn = false
        hasValidToken = false
        vaultBound = nil
        
        // 通知 iPhone 退出
        syncSignOutToiPhone()
    }
    
    /// iPhone 发起的退出（不反向通知，避免循环）
    private func signOutFromiPhone() async {
        await WatchAuthManager.shared.signOut()
        isAppleLoggedIn = false
        hasValidToken = false
        vaultBound = nil
    }
    
    /// 通知 iPhone 退出登录
    private func syncSignOutToiPhone() {
        WatchSessionManager.shared.ensureSessionActive { _ in
            let message: [String: Any] = [
                "action": "signOut",
                "timestamp": Date().timeIntervalSince1970
            ]
            if let session = WCSession.default as WCSession?, session.isReachable {
                session.sendMessage(message, replyHandler: nil) { error in
                    LogManager.shared.warning(.network, "WatchAuthState: signOut to iPhone failed: \(error.localizedDescription)")
                }
                LogManager.shared.info(.network, "WatchAuthState: signOut sent to iPhone")
            }
        }
    }
    
    /// 处理从 iPhone 同步的 token
    /// 如果当前正在显示登录 sheet，自动关闭
    func handleTokenSync(
        accessToken: String,
        refreshToken: String,
        userId: String? = nil,
        vaultEndpoint: String? = nil,
        bound: Bool? = nil
    ) async {
        await WatchAuthManager.shared.handleTokenSync(
            accessToken: accessToken,
            refreshToken: refreshToken,
            userId: userId,
            vaultEndpoint: vaultEndpoint,
            bound: bound
        )
        
        let wasLoggedIn = isAppleLoggedIn
        await refreshAuthStatus()
        
        // 首次登录：迁移野录音
        if !wasLoggedIn && isAppleLoggedIn, let newUserId = userId {
            // 发送通知请求停止录音（如果正在录音）
            NotificationCenter.default.post(name: .stopRecordingBeforeMigration, object: nil)
            
            // 等待录音停止（最多 2 秒）
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            
            // 迁移野录音
            let migratedCount = RecordingManager.shared.migrateUnassignedRecordings(to: newUserId)
            if migratedCount > 0 {
                LogManager.shared.info(.app, "WatchAuthState: migrated \(migratedCount) unassigned recordings to user \(newUserId.prefix(10))…")
            }
        }
        
        // 如果正在显示登录页面，自动关闭（iPhone 已完成登录）
        if showAuthSheet {
            showAuthSheet = false
        }
        
        // Token 同步后自动刷新上传状态
        Task {
            await VaultUploader.shared.syncUploadStatus()
        }
    }
}

extension Notification.Name {
    static let stopRecordingBeforeMigration = Notification.Name("stopRecordingBeforeMigration")
}
