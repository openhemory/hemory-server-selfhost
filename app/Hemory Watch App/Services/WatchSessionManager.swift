//
//  WatchSessionManager.swift
//  Hemory Watch App
//
//  Watch-side WatchConnectivity manager for file transfer to iPhone
//  优化版本：移除不当的 WKExtendedRuntimeSession，依赖 WCSession 自带队列
//  降低并发到1，使用事件驱动+指数退避替代固定超时
//

import Foundation
import WatchConnectivity
import WatchKit
import Combine

class WatchSessionManager: NSObject, ObservableObject {
    static let shared = WatchSessionManager()

    private var session: WCSession?
    @Published var isPhoneReachable = false
    @Published var transferringFileNames: Set<String> = []
    @Published var syncProgress: Double = 0
    
    // MARK: - 传输配置（优化后）
    /// 并发传输数量：降为1，避免拥塞
    private let maxConcurrentTransfers: Int = 1
    /// 自动同步开关
    var autoSyncOnRecordingComplete: Bool = true

    // 当前活跃的传输
    private var activeTransfers: [String: WCSessionFileTransfer] = [:]
    private var transferProgressTimers: [String: Timer] = [:]
    private var lastLoggedProgress: [String: Int] = [:]
    
    // 同步队列管理器（文件持久化）
    private let syncQueue = SyncQueueManager.shared
    
    // 网络状态观察（用于事件驱动重试）
    private var reachabilityObserver: AnyCancellable?

    // Callback for sync completion
    var onSyncComplete: ((String, Bool) -> Void)?

    private override init() {
        super.init()
        setupSession()
        setupReachabilityObserver()
    }

    private func setupSession() {
        #if targetEnvironment(simulator)
        print("⚠️ [WatchSession] Running on SIMULATOR - WatchConnectivity will NOT work!")
        return
        #endif
        
        if WCSession.isSupported() {
            session = WCSession.default
            session?.delegate = self
            session?.activate()
            print("⌚️ [WatchSession] WCSession setup complete, activating...")
        } else {
            print("❌ [WatchSession] WCSession not supported on this device")
        }
    }
    
    // MARK: - 事件驱动重试（替代固定超时）
    
    private func setupReachabilityObserver() {
        reachabilityObserver = $isPhoneReachable
            .removeDuplicates()
            .filter { $0 }
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.processPendingQueue()
            }
    }
    
    /// 处理待同步队列（事件驱动）
    private func processPendingQueue() {
        guard activeTransfers.count < maxConcurrentTransfers else {
            print("ℹ️ [WatchSession] Transfer in progress, skipping queue processing")
            return
        }
        
        // 检查是否应该暂停同步
        if shouldPauseSync() {
            print("⏸️ [WatchSession] Sync paused due to low battery")
            return
        }
        
        guard let nextItem = syncQueue.getNextPendingItem() else {
            print("ℹ️ [WatchSession] No pending items to sync")
            return
        }
        
        let fileManager = FileManager.default
        guard let documentsPath = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return
        }
        
        let fileURL = documentsPath.appendingPathComponent(nextItem.filePath)
        
        if fileManager.fileExists(atPath: fileURL.path) {
            transferRecording(fileURL: fileURL, fileName: nextItem.fileName, fileHash: nextItem.fileHash)
        } else {
            syncQueue.markFailed(fileName: nextItem.fileName, error: "File not found")
            processPendingQueue()
        }
    }
    
    // MARK: - Session Management
    
    func ensureSessionActive() {
        #if targetEnvironment(simulator)
        print("⚠️ [WatchSession] Simulator - skipping session check")
        return
        #endif
        
        guard let session = session else {
            print("❌ [WatchSession] No session, calling setupSession...")
            setupSession()
            return
        }
        
        print("⌚️ [WatchSession] Session state: \(session.activationState.rawValue), reachable: \(session.isReachable)")
        
        if session.activationState != .activated {
            print("⌚️ [WatchSession] Session not activated, re-activating...")
            session.activate()
        }
        
        if session.isReachable {
            processPendingQueue()
        }
    }

    /// Transfer a recording file to iPhone
    func transferRecording(fileURL: URL, fileName: String, fileHash: String? = nil) {
        guard let session = session else {
            print("❌ WCSession not available")
            onSyncComplete?(fileName, false)
            return
        }

        guard session.activationState == .activated else {
            print("❌ WCSession not activated, queuing for later")
            enqueueForSync(fileURL: fileURL, fileName: fileName)
            return
        }
        
        print("📱 [SYNC] isCompanionAppInstalled: \(session.isCompanionAppInstalled)")
        print("📱 [SYNC] isReachable: \(session.isReachable)")
        print("📱 [SYNC] outstandingFileTransfers: \(session.outstandingFileTransfers.count)")
        
        guard session.isCompanionAppInstalled else {
            print("❌ Companion app not installed")
            onSyncComplete?(fileName, false)
            return
        }

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            print("❌ File not found: \(fileURL.path)")
            onSyncComplete?(fileName, false)
            return
        }
        
        // 幂等检查
        if activeTransfers[fileName] != nil || transferringFileNames.contains(fileName) {
            print("ℹ️ [SYNC] Already transferring: \(fileName)")
            return
        }
        
        // 并发限制
        if activeTransfers.count >= maxConcurrentTransfers {
            print("⏳ [SYNC] Max concurrent transfers reached, queuing: \(fileName)")
            enqueueForSync(fileURL: fileURL, fileName: fileName)
            return
        }

        let fileSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int64) ?? 0
        print("📤 [SYNC] Starting transfer: \(fileName), size: \(fileSize) bytes")

        syncQueue.markTransferring(fileName: fileName)

        DispatchQueue.main.async {
            self.transferringFileNames.insert(fileName)
        }

        let hash = fileHash ?? SyncQueueManager.calculateFileHash(at: fileURL) ?? ""

        let metadata: [String: Any] = [
            "fileName": fileName,
            "fileSize": fileSize,
            "fileHash": hash,
            "timestamp": Date().timeIntervalSince1970
        ]

        let transfer = session.transferFile(fileURL, metadata: metadata)
        activeTransfers[fileName] = transfer
        
        startProgressMonitoring(for: fileName, transfer: transfer)
    }
    
    /// 将文件加入同步队列
    private func enqueueForSync(fileURL: URL, fileName: String) {
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int64) ?? 0
        let hash = SyncQueueManager.calculateFileHash(at: fileURL) ?? ""
        let createdAt = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.creationDate] as? Date) ?? Date()
        
        let relativePath = "rec_files/\(fileName)"
        
        syncQueue.enqueue(
            fileName: fileName,
            filePath: relativePath,
            fileSize: fileSize,
            fileHash: hash,
            createdAt: createdAt
        )
    }
    
    /// Auto-sync a newly completed recording
    func autoSyncNewRecording(fileURL: URL, fileName: String) {
        guard autoSyncOnRecordingComplete else {
            print("ℹ️ [AUTO-SYNC] Disabled, skipping: \(fileName)")
            return
        }
        
        print("🔄 [AUTO-SYNC] Auto-syncing new recording: \(fileName)")
        
        enqueueForSync(fileURL: fileURL, fileName: fileName)
        
        if activeTransfers.count < maxConcurrentTransfers {
            transferRecording(fileURL: fileURL, fileName: fileName)
        }
    }

    // MARK: - Progress Monitoring
    
    private func startProgressMonitoring(for fileName: String, transfer: WCSessionFileTransfer) {
        transferProgressTimers[fileName]?.invalidate()
        lastLoggedProgress[fileName] = -1

        let timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
            guard let self = self else {
                timer.invalidate()
                return
            }

            let progress = transfer.progress.fractionCompleted
            let progressPercent = Int(progress * 100)

            DispatchQueue.main.async {
                if self.activeTransfers.isEmpty {
                    self.syncProgress = progress
                } else {
                    let totalProgress = self.activeTransfers.values.reduce(0.0) { $0 + $1.progress.fractionCompleted }
                    self.syncProgress = totalProgress / Double(self.activeTransfers.count)
                }
            }

            let lastProgress = self.lastLoggedProgress[fileName] ?? -1
            if progressPercent % 20 == 0 && progressPercent != lastProgress {
                self.lastLoggedProgress[fileName] = progressPercent
                print("📊 [\(fileName)] Transfer progress: \(progressPercent)%")

                if progressPercent >= 100 {
                    print("✅ [\(fileName)] Transfer data sent, waiting for system callback...")
                    self.syncQueue.markWaitingAck(fileName: fileName)
                }
            }
        }
        
        transferProgressTimers[fileName] = timer
    }
    
    private func stopProgressMonitoring(for fileName: String) {
        transferProgressTimers[fileName]?.invalidate()
        transferProgressTimers.removeValue(forKey: fileName)
        lastLoggedProgress.removeValue(forKey: fileName)
    }

    private func handleTransferCompletion(fileName: String, success: Bool, error: String? = nil) {
        stopProgressMonitoring(for: fileName)
        activeTransfers.removeValue(forKey: fileName)

        DispatchQueue.main.async {
            self.transferringFileNames.remove(fileName)
            
            if self.activeTransfers.isEmpty {
                self.syncProgress = success ? 1.0 : 0
            }
        }

        if success {
            print("✅ [SYNC] File transfer completed: \(fileName)")
            syncQueue.confirmCompleted(fileName: fileName)
        } else {
            print("❌ [SYNC] File transfer failed: \(fileName), error: \(error ?? "unknown")")
            syncQueue.markFailed(fileName: fileName, error: error ?? "Transfer failed")
        }

        onSyncComplete?(fileName, success)
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.processPendingQueue()
        }
    }

    func isTransferring(fileName: String) -> Bool {
        return transferringFileNames.contains(fileName)
    }

    func getCurrentProgress() -> Double {
        return syncProgress
    }
    
    // MARK: - 磁盘与电量策略
    
    func shouldPauseSync() -> Bool {
        let device = WKInterfaceDevice.current()
        let batteryLevel = device.batteryLevel
        let isCharging = device.batteryState == .charging || device.batteryState == .full
        
        if batteryLevel >= 0 && batteryLevel < 0.10 && !isCharging {
            print("⚠️ [SYNC] Low battery (\(Int(batteryLevel * 100))%), pausing sync")
            return true
        }
        
        return false
    }
    
    func getPendingSyncCount() -> Int {
        return syncQueue.getPendingItems().count
    }
}

// MARK: - WCSessionDelegate
extension WatchSessionManager: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if let error = error {
            print("❌ [WatchSession] Activation failed: \(error)")
            
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                print("⌚️ [WatchSession] Attempting to re-activate after error...")
                self?.session?.activate()
            }
        } else {
            print("✅ [WatchSession] Activated successfully!")
            print("⌚️ ========== Watch Session Status ==========")
            print("⌚️ Activation state: \(activationState.rawValue)")
            print("⌚️ iPhone reachable: \(session.isReachable)")
            #if os(watchOS)
            print("⌚️ Companion app installed: \(session.isCompanionAppInstalled)")
            #endif
            print("⌚️ ============================================")
            DispatchQueue.main.async {
                self.isPhoneReachable = session.isReachable
            }
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.isPhoneReachable = session.isReachable
            print("📱 ========== Reachability Changed ==========")
            print("📱 Phone reachable: \(session.isReachable)")
            print("📱 ============================================")
        }
    }
    
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        print("📱 Received userInfo: \(userInfo)")
        if let action = userInfo["action"] as? String {
            switch action {
            case "syncComplete":
                if let fileName = userInfo["fileName"] as? String,
                   let success = userInfo["success"] as? Bool {
                    print("📱 Received syncComplete (userInfo): \(fileName), success: \(success)")
                    let fileHash = userInfo["fileHash"] as? String
                    if success {
                        syncQueue.confirmCompleted(fileName: fileName, fileHash: fileHash)
                    }
                    handleTransferCompletion(fileName: fileName, success: success)
                }
            case "wakeUp":
                print("📱 Received wakeUp request from iPhone")
                if let requestFileList = userInfo["requestFileList"] as? Bool, requestFileList {
                    DispatchQueue.main.async {
                        self.pushAllUnsyncedFiles()
                    }
                }
            case "requestFile":
                if let fileName = userInfo["fileName"] as? String {
                    print("📱 Received requestFile (userInfo): \(fileName)")
                    DispatchQueue.main.async {
                        self.handleRequestFileFromUserInfo(fileName: fileName)
                    }
                }
            default:
                break
            }
        }
    }
    
    // MARK: - Auto-Push Files
    
    private func pushAllUnsyncedFiles() {
        if shouldPauseSync() {
            print("⏸️ [SYNC] Sync paused due to low battery")
            return
        }
        
        let fileManager = FileManager.default
        guard let documentsPath = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            print("❌ Cannot access documents directory")
            return
        }
        
        let recFilesPath = documentsPath.appendingPathComponent("rec_files", isDirectory: true)
        
        do {
            if !fileManager.fileExists(atPath: recFilesPath.path) {
                try fileManager.createDirectory(at: recFilesPath, withIntermediateDirectories: true)
            }
            
            let files = try fileManager.contentsOfDirectory(
                at: recFilesPath,
                includingPropertiesForKeys: [.fileSizeKey, .creationDateKey],
                options: [.skipsHiddenFiles]
            )
            
            let wavFiles = files.filter {
                let ext = $0.pathExtension.lowercased()
                let fileName = $0.lastPathComponent
                return ext == "wav" && !fileName.hasPrefix("_")
            }
            
            if wavFiles.isEmpty {
                print("📱 No WAV files to push")
                return
            }
            
            print("📱 Queuing \(wavFiles.count) files for sync")
            
            for fileURL in wavFiles {
                enqueueForSync(fileURL: fileURL, fileName: fileURL.lastPathComponent)
            }
            
            processPendingQueue()
            
        } catch {
            print("❌ Failed to list files for auto-push: \(error)")
        }
    }
    
    private func handleRequestFileFromUserInfo(fileName: String) {
        let fileManager = FileManager.default
        guard let documentsPath = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            print("❌ Cannot access documents directory")
            return
        }
        
        let fileURL = documentsPath.appendingPathComponent("rec_files", isDirectory: true).appendingPathComponent(fileName)
        
        guard fileManager.fileExists(atPath: fileURL.path) else {
            print("❌ File not found: \(fileName)")
            return
        }
        
        print("📤 Transferring requested file: \(fileName)")
        transferRecording(fileURL: fileURL, fileName: fileName)
    }

    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let fileName = fileTransfer.file.metadata?["fileName"] as? String ?? fileTransfer.file.fileURL.lastPathComponent
        print("📥 didFinish callback received for: \(fileName)")

        if let error = error {
            handleTransferCompletion(fileName: fileName, success: false, error: error.localizedDescription)
        } else {
            handleTransferCompletion(fileName: fileName, success: true)
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if let action = message["action"] as? String {
            switch action {
            case "syncComplete":
                if let fileName = message["fileName"] as? String,
                   let success = message["success"] as? Bool {
                    print("📱 Received syncComplete message: \(fileName), success: \(success)")
                    let fileHash = message["fileHash"] as? String
                    if success {
                        syncQueue.confirmCompleted(fileName: fileName, fileHash: fileHash)
                    }
                    handleTransferCompletion(fileName: fileName, success: success)
                }
            default:
                break
            }
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        if let command = message["command"] as? String {
            switch command {
            case "startRecording":
                print("📱 iPhone requested: startRecording")
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .startRecordingFromIntent, object: nil)
                }
                replyHandler(["success": true])
                return
            case "stopRecording":
                print("📱 iPhone requested: stopRecording")
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: Notification.Name("stopRecordingFromIntent"), object: nil)
                }
                replyHandler(["success": true])
                return
            default:
                break
            }
        }

        if let action = message["action"] as? String {
            switch action {
            case "requestFileList":
                handleRequestFileList(replyHandler: replyHandler)
            case "requestFile":
                if let fileName = message["fileName"] as? String {
                    handleRequestFile(fileName: fileName, replyHandler: replyHandler)
                } else {
                    replyHandler(["error": "Missing fileName"])
                }
            default:
                replyHandler(["status": "received"])
            }
        } else {
            replyHandler(["status": "received"])
        }
    }

    // MARK: - iPhone-Initiated Sync Handlers

    private func handleRequestFileList(replyHandler: @escaping ([String: Any]) -> Void) {
        print("📱 iPhone requested file list")

        let fileManager = FileManager.default
        guard let documentsPath = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            print("❌ Cannot access documents directory")
            replyHandler(["error": "Cannot access documents directory"])
            return
        }

        let recFilesPath = documentsPath.appendingPathComponent("rec_files", isDirectory: true)

        do {
            if !fileManager.fileExists(atPath: recFilesPath.path) {
                try fileManager.createDirectory(at: recFilesPath, withIntermediateDirectories: true)
            }

            let files = try fileManager.contentsOfDirectory(
                at: recFilesPath,
                includingPropertiesForKeys: [.fileSizeKey, .creationDateKey],
                options: [.skipsHiddenFiles]
            )

            var fileList: [[String: Any]] = []
            for fileURL in files {
                let ext = fileURL.pathExtension.lowercased()
                let fileName = fileURL.lastPathComponent
                if ext == "wav" && !fileName.hasPrefix("_") {
                    let attributes = try fileManager.attributesOfItem(atPath: fileURL.path)
                    let fileSize = attributes[.size] as? Int64 ?? 0
                    let creationDate = attributes[.creationDate] as? Date ?? Date()
                    let fileHash = SyncQueueManager.calculateFileHash(at: fileURL) ?? ""

                    fileList.append([
                        "fileName": fileName,
                        "fileSize": fileSize,
                        "fileHash": fileHash,
                        "createdAt": creationDate.timeIntervalSince1970
                    ])
                }
            }

            print("📋 Returning \(fileList.count) wav files to iPhone")
            replyHandler(["fileList": fileList])

        } catch {
            print("❌ Failed to get file list: \(error)")
            replyHandler(["error": error.localizedDescription])
        }
    }

    private func handleRequestFile(fileName: String, replyHandler: @escaping ([String: Any]) -> Void) {
        print("📱 iPhone requested file: \(fileName)")

        let fileManager = FileManager.default
        guard let documentsPath = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            replyHandler(["error": "Cannot access documents directory"])
            return
        }

        let fileURL = documentsPath.appendingPathComponent("rec_files", isDirectory: true).appendingPathComponent(fileName)

        guard fileManager.fileExists(atPath: fileURL.path) else {
            print("❌ File not found: \(fileName)")
            replyHandler(["error": "File not found"])
            return
        }

        print("📤 Starting file transfer...")
        transferRecording(fileURL: fileURL, fileName: fileName)
        replyHandler(["status": "transferring"])
    }
}
