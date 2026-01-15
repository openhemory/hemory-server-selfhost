//
//  WatchConnectivityService.swift
//  Hemory
//
//  iOS-Watch 双向同步服务
//

import Foundation
import WatchConnectivity
import os.log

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
    
    override init() {
        super.init()
        setupSession()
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
    
    // MARK: - Receive from Watch
    
    func handleReceivedFile(_ file: WCSessionFile) async {
        logger.info("Received file from Watch: \(file.fileURL.lastPathComponent)")
        
        // 移动到本地存储
        let destDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory/watch_recordings")
        try? FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        
        let destURL = destDir.appendingPathComponent(file.fileURL.lastPathComponent)
        try? FileManager.default.moveItem(at: file.fileURL, to: destURL)
        
        // 通知处理新录音
        NotificationCenter.default.post(name: .watchRecordingReceived, object: destURL)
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
}
