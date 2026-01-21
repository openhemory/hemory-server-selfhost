//
//  WatchConnectivityService.swift
//  Hemory
//
//  iOS-Watch 双向同步服务
//

import Foundation
import WatchConnectivity
import os.log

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
    
    @Published var isReachable = false
    @Published var isPaired = false
    @Published var isWatchAppInstalled = false
    @Published var pendingTransfers: [WCSessionFileTransfer] = []
    @Published var transferProgress: Double = 0
    @Published var receivedFiles: [WatchReceivedFile] = []
    
    // Sync state
    @Published var isSyncing = false
    @Published var syncingFileName: String?
    @Published var pendingFiles: [String] = []
    @Published var syncError: String?
    
    var canSyncWithWatch: Bool {
        return isPaired && isWatchAppInstalled
    }
    
    // iWatch directory for synced files
    private var iWatchDirectory: URL {
        let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsPath.appendingPathComponent("record/iWatch", isDirectory: true)
    }
    
    override init() {
        super.init()
        createiWatchDirectoryIfNeeded()
        setupSession()
        loadReceivedFiles()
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
    
    // MARK: - Setup
    
    private func setupSession() {
        guard WCSession.isSupported() else {
            logger.warning("WatchConnectivity not supported")
            return
        }
        
        session = WCSession.default
        session?.delegate = self
        session?.activate()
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
        
        self.syncError = nil
        
        if session.isReachable {
            self.isSyncing = true
            print("[WatchSync] Requesting file list from Watch (direct message)...")
            
            session.sendMessage(
                ["action": "requestFileList"],
                replyHandler: { [weak self] response in
                    guard let self = self else { return }
                    
                    Task { @MainActor in
                        if let fileList = response["fileList"] as? [[String: Any]] {
                            print("[WatchSync] Received file list from Watch: \(fileList.count) files")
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
        } else if session.isPaired && session.isWatchAppInstalled {
            print("[WatchSync] Watch app not in foreground, sending wake-up request...")
            self.isSyncing = true
            self.syncError = "Please open Hemory on your Watch"
            
            session.transferUserInfo(["action": "wakeUp", "requestFileList": true])
            
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
                guard let self = self else { return }
                if self.isSyncing && !session.isReachable {
                    self.isSyncing = false
                    self.syncError = "Please open Hemory on your Watch to sync"
                }
            }
        } else if !session.isPaired {
            print("[WatchSync] Watch not paired")
            self.syncError = "Apple Watch not paired"
        } else {
            print("[WatchSync] Watch app not installed")
            self.syncError = "Hemory Watch app not installed"
        }
    }
    
    private func processFileList(_ fileList: [[String: Any]]) {
        let localFileNames = Set(receivedFiles.map { $0.fileName })
        
        var filesToSync: [String] = []
        for fileInfo in fileList {
            if let fileName = fileInfo["fileName"] as? String {
                if !localFileNames.contains(fileName) {
                    filesToSync.append(fileName)
                }
            }
        }
        
        if filesToSync.isEmpty {
            print("[WatchSync] All files already synced")
            self.isSyncing = false
            return
        }
        
        print("[WatchSync] Found \(filesToSync.count) files to sync: \(filesToSync)")
        self.pendingFiles = filesToSync
        requestNextFile()
    }
    
    private func requestNextFile() {
        guard !pendingFiles.isEmpty else {
            print("[WatchSync] All files synced successfully")
            self.isSyncing = false
            self.syncingFileName = nil
            self.syncError = nil
            return
        }
        
        let fileName = pendingFiles.first!
        self.syncingFileName = fileName
        requestFileFromWatch(fileName: fileName)
    }
    
    func requestFileFromWatch(fileName: String) {
        guard let session = session else {
            print("[WatchSync] WCSession not available")
            self.isSyncing = false
            self.syncError = "Watch session not available"
            return
        }
        
        guard session.isReachable else {
            print("[WatchSync] Watch is not reachable for file request")
            self.isSyncing = false
            self.syncError = "Watch not reachable. Please open Hemory on your Watch."
            return
        }
        
        print("[WatchSync] Requesting file from Watch: \(fileName)")
        
        session.sendMessage(
            ["action": "requestFile", "fileName": fileName],
            replyHandler: { response in
                if let status = response["status"] as? String {
                    print("[WatchSync] Watch response: \(status)")
                } else if let error = response["error"] as? String {
                    print("[WatchSync] Watch returned error: \(error)")
                    Task { @MainActor in
                        if !(self.pendingFiles.isEmpty) {
                            self.pendingFiles.removeFirst()
                        }
                        self.requestNextFile()
                    }
                }
            },
            errorHandler: { [weak self] error in
                print("[WatchSync] Failed to request file: \(error)")
                Task { @MainActor in
                    if !(self?.pendingFiles.isEmpty ?? true) {
                        self?.pendingFiles.removeFirst()
                    }
                    self?.requestNextFile()
                }
            }
        )
    }
    
    private func onFileReceived(fileName: String) {
        self.pendingFiles.removeAll { $0 == fileName }
        self.requestNextFile()
    }
    
    // MARK: - Receive from Watch
    
    func handleReceivedFile(_ file: WCSessionFile) async {
        let fileName = file.metadata?["fileName"] as? String ?? file.fileURL.lastPathComponent
        let fileSize = file.metadata?["fileSize"] as? Int64 ?? 0
        
        let targetURL = iWatchDirectory.appendingPathComponent(fileName)
        
        do {
            let fileManager = FileManager.default
            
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
            
            print("[WatchSync] Received file from Watch: \(fileName)")
            print("[WatchSync] Saved to: \(targetURL.path)")
            print("[WatchSync] File size: \(actualSize) bytes")
            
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
            print("[WatchSync] Failed to save file from Watch: \(error)")
            sendSyncConfirmation(fileName: fileName, success: false)
            onFileReceived(fileName: fileName)
        }
    }
    
    private func sendSyncConfirmation(fileName: String, success: Bool) {
        guard let session = session, session.isReachable else {
            print("[WatchSync] Watch not reachable for sync confirmation")
            return
        }
        
        session.sendMessage(
            ["action": "syncComplete", "fileName": fileName, "success": success],
            replyHandler: nil,
            errorHandler: { error in
                print("[WatchSync] Failed to send sync confirmation: \(error)")
            }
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
            isReachable = session.isReachable
            logger.info("Reachability changed: \(session.isReachable)")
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
