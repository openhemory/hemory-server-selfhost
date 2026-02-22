//
//  WatchConnectivityService.swift
//  Hemory
//
//  精简版：仅保留 WCSession 激活 + Auth Token 推送到 Watch
//

import Foundation
import WatchConnectivity
import os.log

// MARK: - WatchConnectivityService

@MainActor
class WatchConnectivityService: NSObject, ObservableObject {
    static let shared = WatchConnectivityService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "WatchConnectivity")
    private var session: WCSession?
    
    // Auth token pending sync (for retry on activation)
    private var pendingTokenSync: (
        accessToken: String,
        refreshToken: String,
        userId: String?,
        vaultEndpoint: String?
    )?
    
    // MARK: - Published State
    @Published var isReachable = false
    @Published var isPaired = false
    @Published var isWatchAppInstalled = false
    
    // MARK: - Init
    
    override init() {
        super.init()
        setupSession()
    }
    
    // MARK: - Session Setup
    
    private func setupSession() {
        guard WCSession.isSupported() else {
            logger.warning("WatchConnectivity not supported")
            return
        }
        
        session = WCSession.default
        session?.delegate = self
        session?.activate()
        print("[WatchSync] WCSession setup complete")
    }
    
    func refreshConnectionStatus() {
        guard let session = session else { return }
        
        if session.activationState == .activated {
            isPaired = session.isPaired
            isWatchAppInstalled = session.isWatchAppInstalled
            isReachable = session.isReachable
        } else {
            session.activate()
        }
    }
    
    // MARK: - Auth Token Sync
    
    /// 将认证 token 同步到 Watch App
    /// iPhone 登录成功后调用，Watch 收到后存储到 Keychain
    /// 包含重试机制：session 未激活时暂存，激活后自动重试
    func syncTokensToWatch(
        accessToken: String,
        refreshToken: String,
        userId: String? = nil,
        vaultEndpoint: String? = nil
    ) {
        guard let session = session else {
            print("[WatchSync] No session, caching token sync for retry")
            pendingTokenSync = (accessToken, refreshToken, userId, vaultEndpoint)
            return
        }
        
        guard session.activationState == .activated else {
            print("[WatchSync] Session not activated, caching token sync for retry")
            pendingTokenSync = (accessToken, refreshToken, userId, vaultEndpoint)
            return
        }
        
        guard session.isPaired && session.isWatchAppInstalled else {
            print("[WatchSync] Watch not available yet, caching token sync for retry when watch becomes available")
            pendingTokenSync = (accessToken, refreshToken, userId, vaultEndpoint)
            return
        }
        
        // Clear pending since we're about to send
        pendingTokenSync = nil
        
        var message: [String: Any] = [
            "action": "syncAuthTokens",
            "accessToken": accessToken,
            "refreshToken": refreshToken,
            "timestamp": Date().timeIntervalSince1970
        ]
        if let userId {
            message["userId"] = userId
        }
        if let vaultEndpoint, !vaultEndpoint.isEmpty {
            message["vaultEndpoint"] = vaultEndpoint
        }
        
        if session.isReachable {
            session.sendMessage(message, replyHandler: { response in
                print("[WatchSync] Token sync response: \(response)")
            }, errorHandler: { error in
                print("[WatchSync] Token sync via message failed: \(error.localizedDescription)")
                // Fallback to transferUserInfo for eventual delivery
                session.transferUserInfo(message)
                print("[WatchSync] Token sync queued via transferUserInfo")
            })
            print("[WatchSync] Token sync sent via sendMessage")
        } else {
            session.transferUserInfo(message)
            print("[WatchSync] Watch not reachable, token sync queued via transferUserInfo")
        }
    }
    
    /// 重试暂存的 token 同步（session 激活后调用）
    private func retryPendingTokenSync() {
        guard let pending = pendingTokenSync else { return }
        print("[WatchSync] Retrying pending token sync after session activation")
        syncTokensToWatch(
            accessToken: pending.accessToken,
            refreshToken: pending.refreshToken,
            userId: pending.userId,
            vaultEndpoint: pending.vaultEndpoint
        )
    }
}

// MARK: - WCSessionDelegate

extension WatchConnectivityService: WCSessionDelegate {
    
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            if let error = error {
                logger.error("Activation failed: \(error.localizedDescription)")
                return
            }
            
            isPaired = session.isPaired
            isWatchAppInstalled = session.isWatchAppInstalled
            isReachable = session.isReachable
            
            print("[WatchSync] Session activated: paired=\(session.isPaired), installed=\(session.isWatchAppInstalled)")
            
            retryPendingTokenSync()
        }
    }
    
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {
        Task { @MainActor in
            logger.info("Session became inactive")
        }
    }
    
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        Task { @MainActor in
            logger.info("Session deactivated")
            session.activate()
        }
    }
    
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            isReachable = session.isReachable
            isPaired = session.isPaired
            isWatchAppInstalled = session.isWatchAppInstalled
        }
    }
    
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            isPaired = session.isPaired
            isWatchAppInstalled = session.isWatchAppInstalled
            isReachable = session.isReachable
            
            // Watch 配对/安装状态变化后，重试暂存的 token 同步
            if session.isPaired && session.isWatchAppInstalled {
                retryPendingTokenSync()
            }
        }
    }
    
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in
            handleMessage(message)
        }
    }
    
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in
            let reply = handleMessage(message)
            replyHandler(reply)
        }
    }
    
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        Task { @MainActor in
            handleMessage(userInfo)
        }
    }
    
    @MainActor
    @discardableResult
    private func handleMessage(_ message: [String: Any]) -> [String: Any] {
        guard let action = message["action"] as? String else {
            return ["error": "No action specified"]
        }
        
        switch action {
        case "recordingStarted":
            logger.info("Watch started recording")
            NotificationCenter.default.post(name: .watchRecordingStarted, object: nil)
            return ["status": "ok"]
            
        case "recordingStopped":
            logger.info("Watch stopped recording")
            NotificationCenter.default.post(name: .watchRecordingStopped, object: message["duration"])
            return ["status": "ok"]
            
        case "uploadComplete":
            logger.info("Watch upload completed")
            NotificationCenter.default.post(name: .watchUploadCompleted, object: nil)
            return ["status": "ok"]
            
        default:
            return ["status": "unknown action"]
        }
    }
}

// MARK: - Notifications

extension Notification.Name {
    static let watchRecordingStarted = Notification.Name("watchRecordingStarted")
    static let watchRecordingStopped = Notification.Name("watchRecordingStopped")
    static let watchUploadCompleted = Notification.Name("watchUploadCompleted")
}
