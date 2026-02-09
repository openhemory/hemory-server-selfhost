//
//  WatchConnectivityService.swift
//  Hemory
//
//  iOS-Watch 双向同步服务
//  基于设计决策清单实现：
//  - 接收元数据格式 (recordingID, fileSize, crc32, etc.)
//  - SHA-256 ACK 响应
//  - 幂等处理 (recordingID 为主键)
//  - BGProcessingTask 后台处理
//

import Foundation
import WatchConnectivity
import UIKit
import os.log
import BackgroundTasks

// MARK: - Watch Recording Model (iPhone side)

struct WatchRecording: Identifiable, Codable {
    let id: UUID                    // recordingID
    let fileName: String            // <recordingID>.m4a
    let fileSize: Int64
    let crc32: UInt32
    let createdAt: Date
    let duration: TimeInterval
    let sampleRate: Int
    let bitRate: Int
    let codec: String
    let schemaVersion: Int
    
    // Local state
    var localURL: URL?
    var sha256: String?
    var receivedAt: Date?
    
    var formattedSize: String {
        if fileSize < 1024 {
            return "\(fileSize) B"
        } else if fileSize < 1024 * 1024 {
            return String(format: "%.1f KB", Double(fileSize) / 1024.0)
        } else {
            return String(format: "%.1f MB", Double(fileSize) / (1024.0 * 1024.0))
        }
    }
    
    var formattedDuration: String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
    
    var formattedDate: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter.string(from: createdAt)
    }
}

// MARK: - Sync ACK Response

struct SyncAckResponseiOS: Codable {
    let recordingID: String
    let sha256: String
    let fileSize: Int64
    let success: Bool
    let errorMessage: String?
    
    func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "recordingID": recordingID,
            "sha256": sha256,
            "fileSize": fileSize,
            "success": success
        ]
        if let error = errorMessage {
            dict["errorMessage"] = error
        }
        return dict
    }
}

// MARK: - WatchFile Model (for UI display)

enum WatchFileStatus: String, Codable {
    case onWatchOnly = "onWatchOnly"
    case onPhoneOnly = "onPhoneOnly"
    case pending = "pending"
    case syncing = "syncing"
    case synced = "synced"
    case error = "error"
}

struct WatchFile: Identifiable, Codable {
    let id: UUID
    let fileName: String
    let fileSize: Int64
    let createdAt: Date
    let duration: TimeInterval
    var status: WatchFileStatus
    var localURL: URL?
    var errorMessage: String?
    
    var formattedSize: String {
        if fileSize < 1024 {
            return "\(fileSize) B"
        } else if fileSize < 1024 * 1024 {
            return String(format: "%.1f KB", Double(fileSize) / 1024.0)
        } else {
            return String(format: "%.1f MB", Double(fileSize) / (1024.0 * 1024.0))
        }
    }
    
    var formattedDuration: String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
    
    var formattedDate: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter.string(from: createdAt)
    }
}

// MARK: - WatchConnectivityService

@MainActor
class WatchConnectivityService: NSObject, ObservableObject {
    static let shared = WatchConnectivityService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "WatchConnectivity")
    private var session: WCSession?
    private var backgroundTaskId: UIBackgroundTaskIdentifier = .invalid
    
    // Auth token pending sync (for retry on activation)
    private var pendingTokenSync: (accessToken: String, refreshToken: String)?
    
    // MARK: - Published State
    @Published var isReachable = false
    @Published var isPaired = false
    @Published var isWatchAppInstalled = false
    @Published var isSyncing = false
    @Published var syncError: String?
    
    // Received recordings
    @Published var receivedRecordings: [WatchRecording] = []
    
    // Watch files (from watch file list)
    @Published var watchFiles: [WatchFile] = []
    
    // Sync progress
    @Published var currentSyncingFile: String?
    @Published var currentSyncProgress: Double = 0
    @Published var pendingSyncCount: Int = 0
    
    // MARK: - Computed Properties
    
    var canSyncWithWatch: Bool {
        isPaired && isWatchAppInstalled && isReachable
    }
    
    var mergedFiles: [WatchFile] {
        var files: [WatchFile] = []
        
        // Add watch files
        for watchFile in watchFiles {
            var file = watchFile
            // Check if already synced
            if receivedRecordings.contains(where: { $0.id == watchFile.id }) {
                file.status = .synced
                file.localURL = getRecordingURL(receivedRecordings.first(where: { $0.id == watchFile.id })!)
            }
            files.append(file)
        }
        
        // Add synced files not in watch list
        for recording in receivedRecordings {
            if !files.contains(where: { $0.id == recording.id }) {
                files.append(WatchFile(
                    id: recording.id,
                    fileName: recording.fileName,
                    fileSize: recording.fileSize,
                    createdAt: recording.createdAt,
                    duration: recording.duration,
                    status: .synced,
                    localURL: recording.localURL
                ))
            }
        }
        
        return files.sorted { $0.createdAt > $1.createdAt }
    }
    
    // MARK: - Storage
    
    private var iWatchDirectory: URL {
        let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsPath.appendingPathComponent("record/iWatch", isDirectory: true)
    }
    
    private var recordingsIndexURL: URL {
        iWatchDirectory.appendingPathComponent("recordings_index.json")
    }
    
    // MARK: - Init
    
    override init() {
        super.init()
        createDirectoryIfNeeded()
        setupSession()
        loadRecordingsIndex()
        registerBackgroundTasks()
    }
    
    private func createDirectoryIfNeeded() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: iWatchDirectory.path) {
            do {
                try fm.createDirectory(at: iWatchDirectory, withIntermediateDirectories: true)
                
                // Set file protection
                try fm.setAttributes(
                    [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                    ofItemAtPath: iWatchDirectory.path
                )
                
                // Exclude from backup
                var url = iWatchDirectory
                var resourceValues = URLResourceValues()
                resourceValues.isExcludedFromBackup = true
                try url.setResourceValues(resourceValues)
                
                print("[WatchSync] Created iWatch directory")
            } catch {
                print("[WatchSync] Failed to create directory: \(error)")
            }
        }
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
    
    // MARK: - Background Tasks
    
    private func registerBackgroundTasks() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: "app.hemory.watchsync.processing",
            using: nil
        ) { [weak self] task in
            self?.handleBackgroundProcessing(task: task as! BGProcessingTask)
        }
    }
    
    func scheduleBackgroundProcessing() {
        let request = BGProcessingTaskRequest(identifier: "app.hemory.watchsync.processing")
        request.requiresNetworkConnectivity = false
        request.requiresExternalPower = false
        
        do {
            try BGTaskScheduler.shared.submit(request)
            print("[WatchSync] Scheduled background processing task")
        } catch {
            print("[WatchSync] Failed to schedule background task: \(error)")
        }
    }
    
    func handleBackgroundProcessing(task: BGProcessingTask) {
        task.expirationHandler = {
            task.setTaskCompleted(success: false)
        }
        
        // Process any pending work (e.g., cloud upload)
        Task {
            // Add cloud upload logic here if needed
            task.setTaskCompleted(success: true)
        }
    }
    
    // MARK: - Recordings Index
    
    private func loadRecordingsIndex() {
        guard FileManager.default.fileExists(atPath: recordingsIndexURL.path) else {
            return
        }
        
        do {
            let data = try Data(contentsOf: recordingsIndexURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            receivedRecordings = try decoder.decode([WatchRecording].self, from: data)
            print("[WatchSync] Loaded \(receivedRecordings.count) recordings from index")
        } catch {
            print("[WatchSync] Failed to load recordings index: \(error)")
        }
    }
    
    private func saveRecordingsIndex() {
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted]
            let data = try encoder.encode(receivedRecordings)
            try data.write(to: recordingsIndexURL, options: .atomic)
        } catch {
            print("[WatchSync] Failed to save recordings index: \(error)")
        }
    }
    
    // MARK: - File Handling
    
    func handleReceivedFile(_ file: WCSessionFile) async {
        // Start background task for file processing
        startBackgroundTask()
        defer { endBackgroundTask() }
        
        let metadata = file.metadata ?? [:]
        
        // Parse metadata
        guard let recordingIDString = metadata["recordingID"] as? String,
              let recordingID = UUID(uuidString: recordingIDString) else {
            print("[WatchSync] Missing recordingID")
            // Try legacy format
            await handleLegacyFile(file)
            return
        }
        
        let expectedFileSize = metadata["fileSize"] as? Int64 ?? 0
        let expectedCRC32 = metadata["crc32"] as? UInt32 ?? 0
        let createdAtTimestamp = metadata["createdAt"] as? TimeInterval ?? Date().timeIntervalSince1970
        let duration = metadata["duration"] as? TimeInterval ?? 0
        let sampleRate = metadata["sampleRate"] as? Int ?? 16000
        let bitRate = metadata["bitRate"] as? Int ?? 48000
        let codec = metadata["codec"] as? String ?? "aac-lc"
        let schemaVersion = metadata["schemaVersion"] as? Int ?? 1
        
        print("[WatchSync] ========== Receiving File ==========")
        print("[WatchSync] Recording ID: \(recordingID)")
        print("[WatchSync] Expected size: \(expectedFileSize) bytes")
        print("[WatchSync] Duration: \(duration)s")
        print("[WatchSync] Codec: \(codec)")
        
        // Determine file extension based on codec
        let fileExtension = codec.contains("aac") ? "m4a" : "wav"
        let fileName = "\(recordingID.uuidString).\(fileExtension)"
        let targetURL = iWatchDirectory.appendingPathComponent(fileName)
        
        do {
            let fm = FileManager.default
            
            // Check source file
            guard fm.fileExists(atPath: file.fileURL.path) else {
                print("[WatchSync] Source file does not exist")
                sendAck(recordingID: recordingID, success: false, error: "Source file missing")
                return
            }
            
            // Remove existing file (idempotent)
            if fm.fileExists(atPath: targetURL.path) {
                try fm.removeItem(at: targetURL)
                print("[WatchSync] Replaced existing file")
            }
            
            // Move file to target location
            try fm.moveItem(at: file.fileURL, to: targetURL)
            
            // Set file protection
            try fm.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: targetURL.path
            )
            
            // Get actual file size
            let attrs = try fm.attributesOfItem(atPath: targetURL.path)
            let actualFileSize = attrs[.size] as? Int64 ?? 0
            
            // Calculate SHA-256
            guard let sha256 = SHA256Helper.hash(at: targetURL) else {
                print("[WatchSync] Failed to calculate SHA-256")
                sendAck(recordingID: recordingID, success: false, error: "SHA-256 calculation failed")
                return
            }
            
            print("[WatchSync] File saved successfully")
            print("[WatchSync] Actual size: \(actualFileSize) bytes")
            print("[WatchSync] SHA256: \(sha256.prefix(16))...")
            
            // Create recording entry
            var recording = WatchRecording(
                id: recordingID,
                fileName: fileName,
                fileSize: actualFileSize,
                crc32: expectedCRC32,
                createdAt: Date(timeIntervalSince1970: createdAtTimestamp),
                duration: duration,
                sampleRate: sampleRate,
                bitRate: bitRate,
                codec: codec,
                schemaVersion: schemaVersion,
                localURL: targetURL,
                sha256: sha256,
                receivedAt: Date()
            )
            
            // Update index (idempotent - replace if exists)
            if let existingIndex = receivedRecordings.firstIndex(where: { $0.id == recordingID }) {
                receivedRecordings[existingIndex] = recording
            } else {
                receivedRecordings.insert(recording, at: 0)
            }
            
            // Sort by creation date
            receivedRecordings.sort { $0.createdAt > $1.createdAt }
            saveRecordingsIndex()
            
            // Send ACK with SHA-256
            sendAck(recordingID: recordingID, sha256: sha256, fileSize: actualFileSize, success: true)
            
            // Post notification
            NotificationCenter.default.post(
                name: .watchFileReceived,
                object: nil,
                userInfo: ["recordingID": recordingID, "fileURL": targetURL]
            )
            
            print("[WatchSync] ========================================")
            
        } catch {
            print("[WatchSync] Failed to save file: \(error)")
            sendAck(recordingID: recordingID, success: false, error: error.localizedDescription)
        }
    }
    
    /// Handle legacy file format (backward compatibility)
    private func handleLegacyFile(_ file: WCSessionFile) async {
        let metadata = file.metadata ?? [:]
        let fileName = metadata["fileName"] as? String ?? file.fileURL.lastPathComponent
        
        print("[WatchSync] Handling legacy file: \(fileName)")
        
        let targetURL = iWatchDirectory.appendingPathComponent(fileName)
        
        do {
            let fm = FileManager.default
            
            if fm.fileExists(atPath: targetURL.path) {
                try fm.removeItem(at: targetURL)
            }
            
            try fm.moveItem(at: file.fileURL, to: targetURL)
            
            // Send legacy ACK
            sendLegacyAck(fileName: fileName, success: true)
            
        } catch {
            print("[WatchSync] Failed to save legacy file: \(error)")
            sendLegacyAck(fileName: fileName, success: false)
        }
    }
    
    // MARK: - ACK Sending
    
    private func sendAck(recordingID: UUID, sha256: String = "", fileSize: Int64 = 0, success: Bool, error: String? = nil) {
        guard let session = session else { return }
        
        let ack = SyncAckResponseiOS(
            recordingID: recordingID.uuidString,
            sha256: sha256,
            fileSize: fileSize,
            success: success,
            errorMessage: error
        )
        
        let message: [String: Any] = [
            "action": "syncAck",
            "ack": ack.toDictionary()
        ]
        
        if session.isReachable {
            session.sendMessage(message, replyHandler: nil) { error in
                print("[WatchSync] Failed to send ACK via message: \(error)")
                // Fallback to transferUserInfo
                session.transferUserInfo(message)
            }
            print("[WatchSync] Sent ACK (message): \(recordingID), success: \(success)")
        } else {
            session.transferUserInfo(message)
            print("[WatchSync] Sent ACK (userInfo): \(recordingID), success: \(success)")
        }
    }
    
    private func sendLegacyAck(fileName: String, success: Bool) {
        guard let session = session else { return }
        
        let message: [String: Any] = [
            "action": "syncComplete",
            "fileName": fileName,
            "success": success
        ]
        
        if session.isReachable {
            session.sendMessage(message, replyHandler: nil, errorHandler: nil)
        } else {
            session.transferUserInfo(message)
        }
    }
    
    // MARK: - Background Task Management
    
    private func startBackgroundTask() {
        guard backgroundTaskId == .invalid else { return }
        
        backgroundTaskId = UIApplication.shared.beginBackgroundTask(withName: "WatchFileSync") { [weak self] in
            self?.endBackgroundTask()
        }
    }
    
    private func endBackgroundTask() {
        guard backgroundTaskId != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskId)
        backgroundTaskId = .invalid
    }
    
    // MARK: - Auth Token Sync
    
    /// 将认证 token 同步到 Watch App
    /// iPhone 登录成功后调用，Watch 收到后存储到 Keychain
    /// 包含重试机制：session 未激活时暂存，激活后自动重试
    func syncTokensToWatch(accessToken: String, refreshToken: String) {
        guard let session = session else {
            print("[WatchSync] No session, caching token sync for retry")
            pendingTokenSync = (accessToken, refreshToken)
            return
        }
        
        guard session.activationState == .activated else {
            print("[WatchSync] Session not activated, caching token sync for retry")
            pendingTokenSync = (accessToken, refreshToken)
            return
        }
        
        guard session.isPaired && session.isWatchAppInstalled else {
            print("[WatchSync] Watch not available yet, caching token sync for retry when watch becomes available")
            // 保留 pendingTokenSync 而非清空，等待 sessionWatchStateDidChange 回调时重试
            pendingTokenSync = (accessToken, refreshToken)
            return
        }
        
        // Clear pending since we're about to send
        pendingTokenSync = nil
        
        let message: [String: Any] = [
            "action": "syncAuthTokens",
            "accessToken": accessToken,
            "refreshToken": refreshToken,
            "timestamp": Date().timeIntervalSince1970
        ]
        
        if session.isReachable {
            session.sendMessage(message, replyHandler: { response in
                print("[WatchSync] Token sync response: \(response)")
            }, errorHandler: { [weak self] error in
                print("[WatchSync] Token sync via message failed: \(error.localizedDescription)")
                // Fallback to transferUserInfo for eventual delivery
                session.transferUserInfo(message)
                print("[WatchSync] Token sync queued via transferUserInfo")
            })
            print("[WatchSync] Token sync sent via sendMessage")
        } else {
            // Watch not reachable, queue for later delivery via transferUserInfo
            // transferUserInfo is guaranteed delivery when Watch becomes reachable
            session.transferUserInfo(message)
            print("[WatchSync] Watch not reachable, token sync queued via transferUserInfo")
        }
    }
    
    /// 重试暂存的 token 同步（session 激活后调用）
    private func retryPendingTokenSync() {
        guard let pending = pendingTokenSync else { return }
        print("[WatchSync] Retrying pending token sync after session activation")
        syncTokensToWatch(accessToken: pending.accessToken, refreshToken: pending.refreshToken)
    }
    
    // MARK: - Public API
    
    func requestFileListFromWatch() {
        guard let session = session, session.activationState == .activated else {
            syncError = "Watch session not activated"
            return
        }
        
        guard session.isPaired && session.isWatchAppInstalled else {
            syncError = session.isPaired ? "Watch app not installed" : "Watch not paired"
            return
        }
        
        syncError = nil
        
        if session.isReachable {
            session.sendMessage(
                ["action": "requestFileList"],
                replyHandler: { [weak self] response in
                    Task { @MainActor in
                        if let fileList = response["fileList"] as? [[String: Any]] {
                            print("[WatchSync] Received file list: \(fileList.count) files")
                            // Process file list if needed
                        }
                    }
                },
                errorHandler: { [weak self] error in
                    Task { @MainActor in
                        self?.syncError = "Failed to communicate with Watch"
                    }
                }
            )
        } else {
            session.transferUserInfo(["action": "wakeUp", "requestFileList": true])
            syncError = "Sync request sent. Watch will respond when ready."
        }
    }
    
    func deleteRecording(_ recording: WatchRecording) {
        if let url = recording.localURL {
            try? FileManager.default.removeItem(at: url)
        }
        
        receivedRecordings.removeAll { $0.id == recording.id }
        saveRecordingsIndex()
    }
    
    func getRecordingURL(_ recording: WatchRecording) -> URL? {
        return recording.localURL ?? iWatchDirectory.appendingPathComponent(recording.fileName)
    }
    
    func refreshReceivedFiles() {
        loadRecordingsIndex()
    }
    
    func deleteReceivedFile(fileName: String) {
        let fileURL = iWatchDirectory.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: fileURL)
        
        receivedRecordings.removeAll { $0.fileName == fileName }
        watchFiles.removeAll { $0.fileName == fileName }
        saveRecordingsIndex()
    }
    
    func requestFileFromWatch(fileName: String) {
        guard let session = session, session.isReachable else {
            syncError = "Watch not reachable"
            return
        }
        
        let message: [String: Any] = [
            "action": "requestFile",
            "fileName": fileName
        ]
        
        session.sendMessage(message, replyHandler: nil) { [weak self] error in
            Task { @MainActor in
                self?.syncError = "Failed to request file: \(error.localizedDescription)"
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
            
            // Retry any pending token sync that was queued before session activation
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
            // 覆盖场景：用户登录时 Watch 尚未配对或未安装 App，之后完成配对/安装
            if session.isPaired && session.isWatchAppInstalled {
                retryPendingTokenSync()
            }
        }
    }
    
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        print("[WatchSync] Received file from Watch")
        Task { @MainActor in
            await handleReceivedFile(file)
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
            
        case "syncLogs":
            return handleSyncLogs(message)
            
        default:
            return ["status": "unknown action"]
        }
    }
    
    // MARK: - Watch Logs Sync to iCloud
    
    @MainActor
    private func handleSyncLogs(_ message: [String: Any]) -> [String: Any] {
        guard let logContent = message["logContent"] as? String,
              let logDate = message["logDate"] as? String else {
            return ["success": false, "error": "Missing log content or date"]
        }
        
        print("[WatchSync] Received logs from Watch for date: \(logDate)")
        
        let success = saveWatchLogsToICloud(content: logContent, dateString: logDate)
        return ["success": success]
    }
    
    private func saveWatchLogsToICloud(content: String, dateString: String) -> Bool {
        let fileManager = FileManager.default
        let iCloudContainerID = "iCloud.app.hemory"
        
        // 获取 iCloud 容器
        guard let containerURL = fileManager.url(forUbiquityContainerIdentifier: iCloudContainerID) else {
            print("[WatchSync] iCloud container not available, saving locally")
            return saveWatchLogsLocally(content: content, dateString: dateString)
        }
        
        let logsDir = containerURL.appendingPathComponent("Documents/watch_logs", isDirectory: true)
        
        // 创建目录
        if !fileManager.fileExists(atPath: logsDir.path) {
            do {
                try fileManager.createDirectory(at: logsDir, withIntermediateDirectories: true)
            } catch {
                print("[WatchSync] Failed to create iCloud logs directory: \(error)")
                return saveWatchLogsLocally(content: content, dateString: dateString)
            }
        }
        
        let logFileName = "hemory_watch_\(dateString).log"
        let logFileURL = logsDir.appendingPathComponent(logFileName)
        
        do {
            // 如果文件已存在，追加内容；否则创建新文件
            if fileManager.fileExists(atPath: logFileURL.path) {
                let existingContent = try String(contentsOf: logFileURL, encoding: .utf8)
                let mergedContent = mergeLogContent(existing: existingContent, new: content)
                try mergedContent.write(to: logFileURL, atomically: true, encoding: .utf8)
            } else {
                try content.write(to: logFileURL, atomically: true, encoding: .utf8)
            }
            
            print("[WatchSync] Watch logs saved to iCloud: \(logFileName)")
            return true
        } catch {
            print("[WatchSync] Failed to save logs to iCloud: \(error)")
            return saveWatchLogsLocally(content: content, dateString: dateString)
        }
    }
    
    private func saveWatchLogsLocally(content: String, dateString: String) -> Bool {
        let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let logsDir = documentsPath.appendingPathComponent("watch_logs", isDirectory: true)
        
        do {
            if !FileManager.default.fileExists(atPath: logsDir.path) {
                try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
            }
            
            let logFileName = "hemory_watch_\(dateString).log"
            let logFileURL = logsDir.appendingPathComponent(logFileName)
            
            if FileManager.default.fileExists(atPath: logFileURL.path) {
                let existingContent = try String(contentsOf: logFileURL, encoding: .utf8)
                let mergedContent = mergeLogContent(existing: existingContent, new: content)
                try mergedContent.write(to: logFileURL, atomically: true, encoding: .utf8)
            } else {
                try content.write(to: logFileURL, atomically: true, encoding: .utf8)
            }
            
            print("[WatchSync] Watch logs saved locally: \(logFileName)")
            return true
        } catch {
            print("[WatchSync] Failed to save logs locally: \(error)")
            return false
        }
    }
    
    /// 合并日志内容，避免重复行
    private func mergeLogContent(existing: String, new: String) -> String {
        let existingLines = Set(existing.components(separatedBy: "\n"))
        let newLines = new.components(separatedBy: "\n")
        
        var result = existing
        for line in newLines {
            if !line.isEmpty && !existingLines.contains(line) {
                result += "\n" + line
            }
        }
        return result
    }
}

// MARK: - Notifications

extension Notification.Name {
    static let watchFileReceived = Notification.Name("watchFileReceived")
    static let watchRecordingStarted = Notification.Name("watchRecordingStarted")
    static let watchRecordingStopped = Notification.Name("watchRecordingStopped")
}
