//
//  WatchConnectivityService.swift
//  Hemory
//
//  iOS-Watch 双向同步服务
//

import Foundation
import WatchConnectivity
import UIKit
import os.log

// MARK: - Watch File Status
enum WatchFileStatus {
    case onWatchOnly      // 仅在手表上
    case synced           // 已同步到手机
    case onPhoneOnly      // 仅在手机上（手表已删除）
    case pending          // 等待同步（在任务队列中）
}

// MARK: - Watch File Model (合并显示用)
struct WatchFile: Identifiable {
    let id: String
    let fileName: String
    let fileSize: Int64
    let createdAt: Date
    let status: WatchFileStatus
    let localURL: URL?
    
    var formattedSize: String {
        if fileSize < 1024 {
            return "\(fileSize) B"
        } else if fileSize < 1024 * 1024 {
            return String(format: "%.1f KB", Double(fileSize) / 1024.0)
        } else {
            return String(format: "%.1f MB", Double(fileSize) / (1024.0 * 1024.0))
        }
    }
    
    var formattedDate: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter.string(from: createdAt)
    }
}

// MARK: - Watch Received File Model
struct WatchReceivedFile: Identifiable {
    let id = UUID()
    let fileName: String
    let fileSize: Int64
    let receivedAt: Date
    let fileURL: URL

    var formattedSize: String {
        if fileSize < 1024 {
            return "\(fileSize) B"
        } else if fileSize < 1024 * 1024 {
            return String(format: "%.1f KB", Double(fileSize) / 1024.0)
        } else {
            return String(format: "%.1f MB", Double(fileSize) / (1024.0 * 1024.0))
        }
    }

    var formattedDate: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: receivedAt)
    }
}

@MainActor
class WatchConnectivityService: NSObject, ObservableObject {
    static let shared = WatchConnectivityService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "WatchConnectivity")
    private var session: WCSession?
    private var backgroundTaskId: UIBackgroundTaskIdentifier = .invalid
    
    @Published var isReachable = false
    @Published var isPaired = false
    @Published var isWatchAppInstalled = false
    @Published var pendingTransfers: [WCSessionFileTransfer] = []
    @Published var transferProgress: Double = 0
    @Published var receivedFiles: [WatchReceivedFile] = []
    
    // Watch files list (from Watch)
    @Published var watchFiles: [[String: Any]] = []
    @Published var mergedFiles: [WatchFile] = []
    
    // Sync state - now driven by TaskQueue
    @Published var isSyncing = false
    @Published var syncError: String?
    
    // Current syncing file (from task queue)
    @Published var currentSyncingFile: String?
    @Published var currentSyncProgress: Double = 0
    
    // Pending sync files info (for UI display)
    @Published var pendingSyncCount: Int = 0
    @Published var completedSyncCount: Int = 0
    @Published var totalSyncCount: Int = 0
    
    var canSyncWithWatch: Bool {
        return isPaired && isWatchAppInstalled
    }
    
    // iWatch directory for synced files
    private var iWatchDirectory: URL {
        let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsPath.appendingPathComponent("record/iWatch", isDirectory: true)
    }
    
    // Track if initial sync has been done this session
    private var hasRequestedFileList = false
    
    override init() {
        super.init()
        createiWatchDirectoryIfNeeded()
        setupSession()
        loadReceivedFiles()
        setupTaskQueueObserver()
        restoreSyncStateFromQueue()
    }
    
    private func createiWatchDirectoryIfNeeded() {
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: iWatchDirectory.path) {
            do {
                try fileManager.createDirectory(at: iWatchDirectory, withIntermediateDirectories: true)
                print("[WatchSync] Created iWatch directory at: \(iWatchDirectory.path)")
            } catch {
                print("[WatchSync] Failed to create iWatch directory: \(error)")
            }
        }
    }
    
    // MARK: - Task Queue Observer
    
    private func setupTaskQueueObserver() {
        Task {
            for await event in await TaskQueueService.shared.events {
                await MainActor.run {
                    handleTaskQueueEvent(event)
                }
            }
        }
    }
    
    private func handleTaskQueueEvent(_ event: TaskQueueEvent) {
        switch event {
        case .taskStarted(let taskId):
            Task {
                let tasks = await TaskQueueService.shared.getAllTasks()
                if let task = tasks.first(where: { $0.id == taskId && $0.type == .watchFileSync }),
                   let syncTask = task.decode(as: WatchFileSyncTask.self) {
                    self.currentSyncingFile = syncTask.fileName
                    self.currentSyncProgress = 0
                    self.isSyncing = true
                }
            }
            
        case .taskProgress(let taskId, let progress):
            Task {
                let tasks = await TaskQueueService.shared.getAllTasks()
                if let task = tasks.first(where: { $0.id == taskId && $0.type == .watchFileSync }) {
                    if task.decode(as: WatchFileSyncTask.self) != nil {
                        self.currentSyncProgress = progress
                    }
                }
            }
            
        case .taskCompleted(let taskId):
            Task {
                let tasks = await TaskQueueService.shared.getAllTasks()
                if tasks.first(where: { $0.id == taskId && $0.type == .watchFileSync }) != nil {
                    self.completedSyncCount += 1
                    self.updateSyncState()
                }
            }
            
        case .taskFailed(let taskId, let error):
            Task {
                let tasks = await TaskQueueService.shared.getAllTasks()
                if let task = tasks.first(where: { $0.id == taskId && $0.type == .watchFileSync }),
                   let syncTask = task.decode(as: WatchFileSyncTask.self) {
                    print("[WatchSync] Task failed for \(syncTask.fileName): \(error)")
                    self.updateSyncState()
                }
            }
            
        case .queueEmpty:
            self.isSyncing = false
            self.currentSyncingFile = nil
            self.currentSyncProgress = 0
            self.endBackgroundTask()
            
        default:
            break
        }
    }
    
    private func updateSyncState() {
        Task {
            let tasks = await TaskQueueService.shared.getAllTasks()
            let watchTasks = tasks.filter { $0.type == .watchFileSync }
            let pending = watchTasks.filter { $0.status == .pending || $0.status == .running }
            
            await MainActor.run {
                self.pendingSyncCount = pending.count
                self.isSyncing = !pending.isEmpty
                
                if pending.isEmpty {
                    self.currentSyncingFile = nil
                    self.currentSyncProgress = 0
                    self.endBackgroundTask()
                }
            }
        }
    }
    
    /// Restore sync state from existing queue tasks on app launch
    private func restoreSyncStateFromQueue() {
        Task {
            let tasks = await TaskQueueService.shared.getAllTasks()
            let watchTasks = tasks.filter { $0.type == .watchFileSync }
            let pending = watchTasks.filter { $0.status == .pending || $0.status == .running }
            let completed = watchTasks.filter { $0.status == .completed }
            
            await MainActor.run {
                self.totalSyncCount = watchTasks.count
                self.pendingSyncCount = pending.count
                self.completedSyncCount = completed.count
                self.isSyncing = !pending.isEmpty
                
                if !pending.isEmpty {
                    print("[WatchSync] Restored \(pending.count) pending sync tasks from queue")
                    self.startBackgroundTask()
                }
            }
        }
    }
    
    // MARK: - Setup
    
    private func setupSession() {
        guard WCSession.isSupported() else {
            logger.warning("WatchConnectivity not supported")
            return
        }
        
        session = WCSession.default
        session?.delegate = self
        session?.activate()
        print("[WatchSync] WCSession setup complete, waiting for activation...")
    }
    
    /// Refresh connection status from current session state
    func refreshConnectionStatus() {
        guard let session = session else {
            print("[WatchSync] No session available")
            return
        }
        
        print("[WatchSync] ========== Refreshing Status ==========")
        print("[WatchSync] activationState: \(session.activationState.rawValue)")
        print("[WatchSync] isPaired: \(session.isPaired)")
        print("[WatchSync] isWatchAppInstalled: \(session.isWatchAppInstalled)")
        print("[WatchSync] isReachable: \(session.isReachable)")
        print("[WatchSync] ============================================")
        
        if session.activationState == .activated {
            isPaired = session.isPaired
            isWatchAppInstalled = session.isWatchAppInstalled
            isReachable = session.isReachable
        } else {
            print("[WatchSync] Session not activated, re-activating...")
            session.activate()
        }
    }
    
    // MARK: - Load Files
    
    func loadReceivedFiles() {
        let fileManager = FileManager.default
        
        do {
            let files = try fileManager.contentsOfDirectory(
                at: iWatchDirectory,
                includingPropertiesForKeys: [.creationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            )
            
            var loadedFiles: [WatchReceivedFile] = []
            
            for fileURL in files {
                let attributes = try fileManager.attributesOfItem(atPath: fileURL.path)
                let creationDate = attributes[.creationDate] as? Date ?? Date()
                let fileSize = attributes[.size] as? Int64 ?? 0
                
                let receivedFile = WatchReceivedFile(
                    fileName: fileURL.lastPathComponent,
                    fileSize: fileSize,
                    receivedAt: creationDate,
                    fileURL: fileURL
                )
                loadedFiles.append(receivedFile)
            }
            
            loadedFiles.sort { $0.receivedAt > $1.receivedAt }
            self.receivedFiles = loadedFiles
            print("[WatchSync] Loaded \(loadedFiles.count) files from iWatch directory")
            
        } catch {
            print("[WatchSync] Failed to load received files: \(error)")
        }
    }
    
    func refreshReceivedFiles() {
        loadReceivedFiles()
        updateMergedFiles()
    }
    
    /// Update merged file list combining Watch files and local files
    func updateMergedFiles() {
        var merged: [WatchFile] = []
        let localFileNames = Set(receivedFiles.map { $0.fileName })
        
        // Add files from Watch
        for fileInfo in watchFiles {
            guard let fileName = fileInfo["fileName"] as? String,
                  let fileSize = fileInfo["fileSize"] as? Int64,
                  let createdAtTimestamp = fileInfo["createdAt"] as? TimeInterval else {
                continue
            }
            
            let createdAt = Date(timeIntervalSince1970: createdAtTimestamp)
            let isOnPhone = localFileNames.contains(fileName)
            let localURL = isOnPhone ? iWatchDirectory.appendingPathComponent(fileName) : nil
            
            let watchFile = WatchFile(
                id: fileName,
                fileName: fileName,
                fileSize: fileSize,
                createdAt: createdAt,
                status: isOnPhone ? .synced : .onWatchOnly,
                localURL: localURL
            )
            merged.append(watchFile)
        }
        
        // Add files only on phone (deleted from Watch)
        // Only mark as onPhoneOnly if we have received watch file list (watchFiles is not empty)
        // If watchFiles is empty, we haven't synced yet, so treat local files as synced
        let watchFileNames = Set(watchFiles.compactMap { $0["fileName"] as? String })
        for localFile in receivedFiles {
            if !watchFileNames.contains(localFile.fileName) {
                let status: WatchFileStatus = watchFiles.isEmpty ? .synced : .onPhoneOnly
                let watchFile = WatchFile(
                    id: localFile.fileName,
                    fileName: localFile.fileName,
                    fileSize: localFile.fileSize,
                    createdAt: localFile.receivedAt,
                    status: status,
                    localURL: localFile.fileURL
                )
                merged.append(watchFile)
            }
        }
        
        // Sort by creation date (newest first)
        merged.sort { $0.createdAt > $1.createdAt }
        self.mergedFiles = merged
        print("[WatchSync] Updated merged files: \(merged.count) total")
    }
    
    func deleteReceivedFile(fileName: String) {
        let fileURL = iWatchDirectory.appendingPathComponent(fileName)
        
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
                print("[WatchSync] Deleted file: \(fileName)")
                self.receivedFiles.removeAll { $0.fileName == fileName }
            }
        } catch {
            print("[WatchSync] Failed to delete file: \(error)")
        }
    }
    
    func getFileURL(fileName: String) -> URL {
        return iWatchDirectory.appendingPathComponent(fileName)
    }
    
    // MARK: - Send Data to Watch
    
    func sendMessage(_ message: [String: Any], replyHandler: (([String: Any]) -> Void)? = nil) {
        guard let session = session, session.isReachable else {
            logger.warning("Watch not reachable")
            return
        }
        
        session.sendMessage(message, replyHandler: replyHandler) { error in
            self.logger.error("Send message failed: \(error.localizedDescription)")
        }
    }
    
    func updateApplicationContext(_ context: [String: Any]) throws {
        guard let session = session else { return }
        try session.updateApplicationContext(context)
        logger.info("Application context updated")
    }
    
    func transferFile(_ url: URL, metadata: [String: Any]? = nil) -> WCSessionFileTransfer? {
        guard let session = session else { return nil }
        let transfer = session.transferFile(url, metadata: metadata)
        pendingTransfers.append(transfer)
        logger.info("File transfer started: \(url.lastPathComponent)")
        return transfer
    }
    
    func sendConversationList(_ conversations: [ConversationSummary]) {
        let data = conversations.map { conv -> [String: Any] in
            [
                "id": conv.id,
                "title": conv.title,
                "date": conv.date.timeIntervalSince1970,
                "duration": conv.duration
            ]
        }
        
        do {
            try updateApplicationContext(["conversations": data])
        } catch {
            logger.error("Failed to send conversations: \(error.localizedDescription)")
        }
    }
    
    // MARK: - iPhone-Initiated Sync
    
    private func processFileList(_ fileList: [[String: Any]]) {
        // Save watch files for merged list
        self.watchFiles = fileList
        self.updateMergedFiles()
        
        let localFileNames = Set(receivedFiles.map { $0.fileName })
        
        print("[WatchSync] ========== File Comparison ==========")
        print("[WatchSync] Watch files (\(fileList.count)):")
        for fileInfo in fileList {
            if let fileName = fileInfo["fileName"] as? String,
               let fileSize = fileInfo["fileSize"] as? Int64 {
                print("[WatchSync]   - \(fileName) (\(fileSize) bytes)")
            }
        }
        print("[WatchSync] Local files (\(localFileNames.count)):")
        for fileName in localFileNames.sorted() {
            print("[WatchSync]   - \(fileName)")
        }
        print("[WatchSync] =====================================")
        
        // Collect files that need to sync (not already on phone)
        var filesToSync: [(name: String, size: Int64, createdAt: Date)] = []
        
        for fileInfo in fileList {
            if let fileName = fileInfo["fileName"] as? String,
               let fileSize = fileInfo["fileSize"] as? Int64 {
                // Skip if already synced locally
                if localFileNames.contains(fileName) {
                    continue
                }
                
                let createdAt = Date(timeIntervalSince1970: fileInfo["createdAt"] as? TimeInterval ?? Date().timeIntervalSince1970)
                filesToSync.append((name: fileName, size: fileSize, createdAt: createdAt))
            }
        }
        
        if filesToSync.isEmpty {
            print("[WatchSync] All files already synced")
            self.isSyncing = false
            self.updateSyncState()
            return
        }
        
        print("[WatchSync] Found \(filesToSync.count) files to sync")
        
        // Clear existing watch sync tasks first to avoid duplicates
        Task {
            let existingTasks = await TaskQueueService.shared.getAllTasks()
            let existingWatchTasks = existingTasks.filter { $0.type == .watchFileSync }
            
            for task in existingWatchTasks {
                await TaskQueueService.shared.cancel(taskId: task.id)
            }
            
            if !existingWatchTasks.isEmpty {
                print("[WatchSync] Cleared \(existingWatchTasks.count) existing sync tasks")
            }
            
            await MainActor.run {
                // Start background task
                self.startBackgroundTask()
                
                // Reset counters
                self.totalSyncCount = filesToSync.count
                self.completedSyncCount = 0
                self.pendingSyncCount = filesToSync.count
                self.isSyncing = true
            }
            
            // Add new tasks to queue
            for file in filesToSync {
                let task = WatchFileSyncTask(
                    fileName: file.name,
                    fileSize: file.size,
                    createdAt: file.createdAt,
                    priority: .normal
                )
                await TaskQueueService.shared.enqueue(task)
                print("[WatchSync] Enqueued sync task: \(file.name)")
            }
        }
    }
    
    /// Request file list from Watch - this will clear existing tasks and re-sync
    /// Note: With High-Speed Mode, Watch pushes files automatically. This is for manual refresh.
    func requestFileListFromWatch() {
        guard let session = session else {
            print("[WatchSync] WCSession not available")
            self.syncError = "Watch connectivity not available"
            return
        }
        
        guard session.activationState == .activated else {
            print("[WatchSync] WCSession not activated: \(session.activationState.rawValue)")
            self.syncError = "Watch session not activated"
            return
        }
        
        print("[WatchSync] ========== Session Status ==========")
        print("[WatchSync] isPaired: \(session.isPaired)")
        print("[WatchSync] isWatchAppInstalled: \(session.isWatchAppInstalled)")
        print("[WatchSync] isReachable: \(session.isReachable)")
        print("[WatchSync] =====================================")
        
        self.syncError = nil
        self.hasRequestedFileList = true
        
        guard session.isPaired && session.isWatchAppInstalled else {
            if !session.isPaired {
                self.syncError = "Apple Watch not paired"
            } else {
                self.syncError = "Hemory Watch app not installed"
            }
            return
        }
        
        if session.isReachable {
            // Watch app is in foreground and reachable - send direct message
            print("[WatchSync] Requesting file list from Watch (direct message)...")
            
            session.sendMessage(
                ["action": "requestFileList"],
                replyHandler: { [weak self] response in
                    guard let self = self else { return }
                    
                    Task { @MainActor in
                        if let fileList = response["fileList"] as? [[String: Any]] {
                            print("[WatchSync] Received file list: \(fileList.count) files")
                            self.processFileList(fileList)
                        } else if let error = response["error"] as? String {
                            print("[WatchSync] Watch returned error: \(error)")
                            self.isSyncing = false
                            self.syncError = error
                        }
                    }
                },
                errorHandler: { [weak self] error in
                    print("[WatchSync] Failed to request file list: \(error)")
                    Task { @MainActor in
                        self?.isSyncing = false
                        self?.syncError = "Failed to communicate with Watch"
                    }
                }
            )
        } else {
            // Watch app may be open (e.g., recording) but not responding to messages
            // Use transferUserInfo which will be delivered when Watch can process it
            print("[WatchSync] Watch not directly reachable, using transferUserInfo...")
            print("[WatchSync] Note: Watch may be in recording mode. File sync will happen when Watch responds.")
            
            // Don't show error - just inform user that sync is queued
            self.syncError = "Syncing... Watch will respond when ready"
            
            // Send via transferUserInfo - guaranteed delivery when Watch processes it
            session.transferUserInfo(["action": "wakeUp", "requestFileList": true])
            
            // Also check if Watch can receive complication updates (indicates app is installed and functioning)
            // If Watch responds via high-speed push mode, we'll receive files directly
            print("[WatchSync] Waiting for Watch to respond or push files directly...")
            
            // Clear sync error after a delay if Watch becomes reachable or responds
            DispatchQueue.main.asyncAfter(deadline: .now() + 10.0) { [weak self] in
                guard let self = self else { return }
                // Only show "open app" message if still not syncing and no files received
                if !session.isReachable && self.syncError == "Syncing... Watch will respond when ready" {
                    self.syncError = "Sync request sent. If no files appear, try opening Watch app."
                }
            }
        }
    }
    
    // MARK: - Background Task Management
    
    private func startBackgroundTask() {
        guard backgroundTaskId == .invalid else { return }
        
        backgroundTaskId = UIApplication.shared.beginBackgroundTask(withName: "WatchFileSync") { [weak self] in
            self?.endBackgroundTask()
        }
        print("[WatchSync] Started background task: \(backgroundTaskId)")
    }
    
    private func endBackgroundTask() {
        guard backgroundTaskId != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskId)
        print("[WatchSync] Ended background task: \(backgroundTaskId)")
        backgroundTaskId = .invalid
    }
    
    // MARK: - File Request (called by TaskQueue - Legacy Pull Mode)
    // Note: With High-Speed Mode enabled on Watch, files are pushed automatically
    // This method is kept for backward compatibility and manual sync requests
    
    func requestFileFromWatch(fileName: String) {
        guard let session = session else {
            print("[WatchSync] WCSession not available")
            self.syncError = "Watch session not available"
            return
        }
        
        // HIGH-SPEED MODE: Don't block on isReachable
        // If Watch is not reachable, we use transferUserInfo which will be delivered when Watch becomes active
        if session.isReachable {
            print("[WatchSync] Requesting file from Watch (direct): \(fileName)")
            
            session.sendMessage(
                ["action": "requestFile", "fileName": fileName],
                replyHandler: { response in
                    if let status = response["status"] as? String {
                        print("[WatchSync] Watch response: \(status)")
                    } else if let error = response["error"] as? String {
                        print("[WatchSync] Watch returned error: \(error)")
                    }
                },
                errorHandler: { error in
                    print("[WatchSync] Failed to request file: \(error)")
                }
            )
        } else {
            print("[WatchSync] Watch not reachable, queuing request via transferUserInfo: \(fileName)")
            // Use transferUserInfo - will be delivered when Watch app opens
            session.transferUserInfo(["action": "requestFile", "fileName": fileName])
        }
    }
    
    private func onFileReceived(fileName: String) {
        // Update merged files list
        self.updateMergedFiles()
        
        // Refresh local files
        self.loadReceivedFiles()
        
        print("[WatchSync] File received and saved: \(fileName)")
    }
    
    // MARK: - Receive from Watch (High-Speed Mode Support)
    
    func handleReceivedFile(_ file: WCSessionFile) async {
        let fileName = file.metadata?["fileName"] as? String ?? file.fileURL.lastPathComponent
        let fileSize = file.metadata?["fileSize"] as? Int64 ?? 0
        let isHighSpeedMode = file.metadata?["highSpeedMode"] as? Bool ?? false
        
        print("[WatchSync] ========== Receiving File ==========")
        print("[WatchSync] File name: \(fileName)")
        print("[WatchSync] Metadata file size: \(fileSize) bytes")
        print("[WatchSync] High-Speed Mode: \(isHighSpeedMode)")
        print("[WatchSync] Source URL: \(file.fileURL.path)")
        
        let targetURL = iWatchDirectory.appendingPathComponent(fileName)
        print("[WatchSync] Target URL: \(targetURL.path)")
        
        do {
            let fileManager = FileManager.default
            
            // Check if source file exists
            if !fileManager.fileExists(atPath: file.fileURL.path) {
                print("[WatchSync] ❌ Source file does not exist!")
                sendSyncConfirmation(fileName: fileName, success: false)
                onFileReceived(fileName: fileName)
                return
            }
            
            // Get actual source file size
            if let sourceAttrs = try? fileManager.attributesOfItem(atPath: file.fileURL.path),
               let sourceSize = sourceAttrs[.size] as? Int64 {
                print("[WatchSync] Source file size on disk: \(sourceSize) bytes")
            }
            
            if fileManager.fileExists(atPath: targetURL.path) {
                try fileManager.removeItem(at: targetURL)
                print("[WatchSync] Replacing existing file: \(fileName)")
            }
            
            try fileManager.moveItem(at: file.fileURL, to: targetURL)
            
            let actualSize: Int64
            if let attrs = try? fileManager.attributesOfItem(atPath: targetURL.path),
               let size = attrs[.size] as? Int64 {
                actualSize = size
            } else {
                actualSize = fileSize
            }
            
            print("[WatchSync] ✅ File saved successfully!")
            print("[WatchSync] Final file size: \(actualSize) bytes")
            print("[WatchSync] ============================================")
            
            let receivedFile = WatchReceivedFile(
                fileName: fileName,
                fileSize: actualSize,
                receivedAt: Date(),
                fileURL: targetURL
            )
            
            self.receivedFiles.removeAll { $0.fileName == fileName }
            self.receivedFiles.insert(receivedFile, at: 0)
            
            sendSyncConfirmation(fileName: fileName, success: true)
            
            NotificationCenter.default.post(
                name: .watchFileReceived,
                object: nil,
                userInfo: ["fileName": fileName, "fileURL": targetURL]
            )
            
            onFileReceived(fileName: fileName)
            
        } catch {
            print("[WatchSync] ❌ Failed to save file: \(error)")
            print("[WatchSync] ============================================")
            sendSyncConfirmation(fileName: fileName, success: false)
            onFileReceived(fileName: fileName)
        }
    }
    
    private func sendSyncConfirmation(fileName: String, success: Bool) {
        guard let session = session else {
            print("[WatchSync] No session for sync confirmation")
            return
        }
        
        let message: [String: Any] = ["action": "syncComplete", "fileName": fileName, "success": success]
        
        if session.isReachable {
            // Watch is reachable, send direct message
            session.sendMessage(
                message,
                replyHandler: nil,
                errorHandler: { error in
                    print("[WatchSync] Failed to send sync confirmation: \(error)")
                }
            )
            print("[WatchSync] Sent sync confirmation (direct): \(fileName), success: \(success)")
        } else {
            // Watch not reachable, use transferUserInfo (will be delivered when Watch app opens)
            session.transferUserInfo(message)
            print("[WatchSync] Sent sync confirmation (userInfo): \(fileName), success: \(success)")
        }
    }
}

// MARK: - WCSessionDelegate

extension WatchConnectivityService: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            if let error = error {
                logger.error("Activation failed: \(error.localizedDescription)")
                print("[WatchSync] ❌ Activation failed: \(error.localizedDescription)")
                return
            }
            
            print("[WatchSync] ========== Session Activated ==========")
            print("[WatchSync] activationState: \(activationState.rawValue)")
            print("[WatchSync] isPaired: \(session.isPaired)")
            print("[WatchSync] isWatchAppInstalled: \(session.isWatchAppInstalled)")
            print("[WatchSync] isReachable: \(session.isReachable)")
            print("[WatchSync] ============================================")
            
            isPaired = session.isPaired
            isWatchAppInstalled = session.isWatchAppInstalled
            isReachable = session.isReachable
            logger.info("WCSession activated: paired=\(session.isPaired), installed=\(session.isWatchAppInstalled)")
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
            print("[WatchSync] ========== Reachability Changed ==========")
            print("[WatchSync] isReachable: \(session.isReachable)")
            print("[WatchSync] isPaired: \(session.isPaired)")
            print("[WatchSync] isWatchAppInstalled: \(session.isWatchAppInstalled)")
            print("[WatchSync] ============================================")
            
            isReachable = session.isReachable
            isPaired = session.isPaired
            isWatchAppInstalled = session.isWatchAppInstalled
            logger.info("Reachability changed: \(session.isReachable)")
        }
    }
    
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            print("[WatchSync] ========== Watch State Changed ==========")
            print("[WatchSync] isPaired: \(session.isPaired)")
            print("[WatchSync] isWatchAppInstalled: \(session.isWatchAppInstalled)")
            print("[WatchSync] isReachable: \(session.isReachable)")
            print("[WatchSync] ============================================")
            
            isPaired = session.isPaired
            isWatchAppInstalled = session.isWatchAppInstalled
            isReachable = session.isReachable
        }
    }
    
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in
            handleMessage(message)
        }
    }
    
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], 
                             replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in
            let reply = handleMessage(message)
            replyHandler(reply)
        }
    }
    
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        print("[WatchSync] ========== didReceive file callback ==========")
        print("[WatchSync] Received file from Watch!")
        print("[WatchSync] File URL: \(file.fileURL)")
        print("[WatchSync] Metadata: \(String(describing: file.metadata))")
        Task { @MainActor in
            await handleReceivedFile(file)
        }
    }
    
    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        Task { @MainActor in
            pendingTransfers.removeAll { $0 == fileTransfer }
            if let error = error {
                logger.error("File transfer failed: \(error.localizedDescription)")
            } else {
                logger.info("File transfer completed")
            }
        }
    }
    
    // MARK: - Message Handling
    
    @MainActor
    @discardableResult
    private func handleMessage(_ message: [String: Any]) -> [String: Any] {
        guard let action = message["action"] as? String else {
            return ["error": "No action specified"]
        }
        
        switch action {
        case "requestConversations":
            // Watch 请求会话列表
            return ["status": "ok"]
            
        case "recordingStarted":
            logger.info("Watch started recording")
            NotificationCenter.default.post(name: .watchRecordingStarted, object: nil)
            return ["status": "ok"]
            
        case "recordingStopped":
            logger.info("Watch stopped recording")
            NotificationCenter.default.post(name: .watchRecordingStopped, object: message["duration"])
            return ["status": "ok"]
            
        default:
            return ["error": "Unknown action"]
        }
    }
}

// MARK: - Models

struct ConversationSummary {
    let id: String
    let title: String
    let date: Date
    let duration: Int
}

// MARK: - Notifications

extension Notification.Name {
    static let watchRecordingReceived = Notification.Name("watchRecordingReceived")
    static let watchRecordingStarted = Notification.Name("watchRecordingStarted")
    static let watchRecordingStopped = Notification.Name("watchRecordingStopped")
    static let watchFileReceived = Notification.Name("watchFileReceived")
}
