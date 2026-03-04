//
//  WatchConnectivityService.swift
//  Hemory
//
//  WCSession 激活 + Auth Token 推送到 Watch + Watch 日志接收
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
        vaultEndpoint: String?,
        bound: Bool?
    )?
    
    // Recording schedule pending sync (for retry on activation/watch state change)
    private var pendingScheduleSync: RecordingSchedule?
    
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
    func syncTokensToWatch(
        accessToken: String,
        refreshToken: String,
        userId: String? = nil,
        vaultEndpoint: String? = nil,
        bound: Bool? = nil
    ) {
        guard let session = session else {
            print("[WatchSync] No session, caching token sync for retry")
            pendingTokenSync = (accessToken, refreshToken, userId, vaultEndpoint, bound)
            return
        }
        
        guard session.activationState == .activated else {
            print("[WatchSync] Session not activated, caching token sync for retry")
            pendingTokenSync = (accessToken, refreshToken, userId, vaultEndpoint, bound)
            return
        }
        
        guard session.isPaired && session.isWatchAppInstalled else {
            print("[WatchSync] Watch not available yet, caching token sync for retry when watch becomes available")
            pendingTokenSync = (accessToken, refreshToken, userId, vaultEndpoint, bound)
            return
        }
        
        // Clear pending since we're about to send
        pendingTokenSync = nil
        
        var message: [String: Any] = [
            "action": "syncAuthTokens",
            "timestamp": Date().timeIntervalSince1970
        ]
        if !accessToken.isEmpty {
            message["accessToken"] = accessToken
        }
        if !refreshToken.isEmpty {
            message["refreshToken"] = refreshToken
        }
        if let userId {
            message["userId"] = userId
        }
        if let vaultEndpoint, !vaultEndpoint.isEmpty {
            message["vaultEndpoint"] = vaultEndpoint
        }
        if let bound {
            message["bound"] = bound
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
            vaultEndpoint: pending.vaultEndpoint,
            bound: pending.bound
        )
        
        // 同步调度规则（确保 Watch 绑定后也能收到）
        if let schedule = RecordingSchedule.load(), schedule.enabled {
            syncScheduleToWatch(schedule)
        }
    }
    
    // MARK: - Sign Out Sync
    
    /// 通知 Watch App 退出登录
    func syncSignOutToWatch() {
        guard let session = session,
              session.activationState == .activated,
              session.isPaired, session.isWatchAppInstalled else {
            print("[WatchSync] Watch not available for signOut sync")
            return
        }
        
        let message: [String: Any] = [
            "action": "signOut",
            "timestamp": Date().timeIntervalSince1970
        ]
        
        if session.isReachable {
            session.sendMessage(message, replyHandler: nil) { error in
                print("[WatchSync] signOut via message failed: \(error.localizedDescription)")
                session.transferUserInfo(message)
            }
            print("[WatchSync] signOut sent via sendMessage")
        } else {
            session.transferUserInfo(message)
            print("[WatchSync] signOut queued via transferUserInfo")
        }
    }
    
    // MARK: - Recording Schedule Sync
    
    /// 将录音调度规则同步到 Watch
    func syncScheduleToWatch(_ schedule: RecordingSchedule) {
        guard let session = session else {
            print("[WatchSync] No session, caching schedule sync for retry")
            pendingScheduleSync = schedule
            return
        }
        
        guard session.activationState == .activated,
              session.isPaired, session.isWatchAppInstalled else {
            print("[WatchSync] Watch not available for schedule sync, caching for retry")
            pendingScheduleSync = schedule
            return
        }
        
        // 即将发送，清除暂存
        pendingScheduleSync = nil
        
        guard let data = try? JSONEncoder().encode(schedule),
              let json = String(data: data, encoding: .utf8) else {
            print("[WatchSync] Failed to encode schedule")
            return
        }
        
        let message: [String: Any] = [
            "action": "syncRecordingSchedule",
            "recordingSchedule": json,
            "timestamp": Date().timeIntervalSince1970
        ]
        
        session.transferUserInfo(message)
        print("[WatchSync] Recording schedule synced via transferUserInfo")
    }
    
    /// 重试暂存的调度同步
    private func retryPendingScheduleSync() {
        guard let schedule = pendingScheduleSync else { return }
        print("[WatchSync] Retrying pending schedule sync")
        syncScheduleToWatch(schedule)
    }
    
    // MARK: - Watch Log Storage
    
    private var watchLogsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("watch-logs", isDirectory: true)
    }
    
    private func ensureWatchLogsDirectory() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: watchLogsDirectory.path) {
            try? fm.createDirectory(at: watchLogsDirectory, withIntermediateDirectories: true)
        }
    }
    
    /// 校验并清理文件名，防止路径穿越和非法字符
    private nonisolated func sanitizedLogFilename(_ raw: String) -> String? {
        // 取最后一段路径，防止 "../" 穿越
        let basename = (raw as NSString).lastPathComponent
        // 只允许字母、数字、下划线、连字符、点号
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-."))
        let cleaned = String(basename.unicodeScalars.filter { allowed.contains($0) })
        // 必须非空且以 .log 结尾
        guard !cleaned.isEmpty, cleaned.hasSuffix(".log") else { return nil }
        return cleaned
    }
    
    private nonisolated func handleReceivedWatchLog(file: WCSessionFile) {
        guard let metadata = file.metadata,
              let type = metadata["type"] as? String, type == "watchLog",
              let rawFilename = metadata["filename"] as? String else {
            print("[WatchSync] Received file transfer but not a watchLog, metadata: \(String(describing: file.metadata))")
            return
        }
        
        // P1: 文件名校验，防止路径穿越 / 越界写入
        guard let filename = sanitizedLogFilename(rawFilename) else {
            print("[WatchSync] Rejected invalid watch log filename: \(rawFilename)")
            return
        }
        
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let logsDir = docs.appendingPathComponent("watch-logs", isDirectory: true)
        
        if !fm.fileExists(atPath: logsDir.path) {
            try? fm.createDirectory(at: logsDir, withIntermediateDirectories: true)
        }
        
        let destURL = logsDir.appendingPathComponent(filename)
        
        // P1: 二次确认目标路径仍在 logsDir 内（防御性检查）
        guard destURL.standardizedFileURL.path.hasPrefix(logsDir.standardizedFileURL.path) else {
            print("[WatchSync] Rejected path escape attempt: \(destURL.path)")
            return
        }
        
        // 检查收到的文件
        let sourceExists = fm.fileExists(atPath: file.fileURL.path)
        let sourceSize = (try? fm.attributesOfItem(atPath: file.fileURL.path)[.size] as? Int64) ?? 0
        print("[WatchSync] Received watch log: \(filename), sourceExists=\(sourceExists), sourceSize=\(sourceSize) bytes, sourcePath=\(file.fileURL.path)")
        
        guard sourceExists, sourceSize > 0 else {
            print("[WatchSync] ERROR: received file is empty or missing")
            return
        }
        
        do {
            // 原子替换：如果目标文件存在，用新文件替换；否则直接移动
            if fm.fileExists(atPath: destURL.path) {
                let oldSize = (try? fm.attributesOfItem(atPath: destURL.path)[.size] as? Int64) ?? 0
                _ = try fm.replaceItemAt(destURL, withItemAt: file.fileURL)
                print("[WatchSync] Replaced old log: \(filename) (\(oldSize) bytes)")
            } else {
                try fm.moveItem(at: file.fileURL, to: destURL)
            }
            
            let newSize = (try? fm.attributesOfItem(atPath: destURL.path)[.size] as? Int64) ?? 0
            print("[WatchSync] Watch log saved: \(filename) (\(newSize) bytes) → \(destURL.path)")
            
            // 清理超过 30 天的旧日志
            cleanupOldWatchLogs(in: logsDir)
            
            // 发送通知，通知 UI 刷新
            let dateStr = metadata["date"] as? String ?? ""
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: .watchLogReceived,
                    object: nil,
                    userInfo: ["filename": filename, "date": dateStr]
                )
            }
        } catch {
            print("[WatchSync] Failed to save watch log: \(error.localizedDescription)")
        }
    }
    
    private nonisolated func cleanupOldWatchLogs(in directory: URL) {
        let fm = FileManager.default
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date())!
        
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey]) else { return }
        
        for file in files {
            if let attrs = try? fm.attributesOfItem(atPath: file.path),
               let created = attrs[.creationDate] as? Date,
               created < cutoff {
                try? fm.removeItem(at: file)
            }
        }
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
            retryPendingScheduleSync()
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
                retryPendingScheduleSync()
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
    
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        handleReceivedWatchLog(file: file)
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
            
        case "signOut":
            logger.info("Watch requested sign out")
            NotificationCenter.default.post(name: .watchRequestedSignOut, object: nil)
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
    static let watchRequestedSignOut = Notification.Name("watchRequestedSignOut")
    static let watchLogReceived = Notification.Name("watchLogReceived")
}
