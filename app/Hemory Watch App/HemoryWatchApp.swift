//
//  HemoryWatchApp.swift
//  Hemory Watch App
//
//  watchOS 应用入口
//

import SwiftUI
import WatchConnectivity

@main
struct HemoryWatchApp: App {
    @StateObject private var appState = WatchAppState()
    
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(appState)
        }
    }
}

@MainActor
class WatchAppState: NSObject, ObservableObject {
    @Published var isRecording = false
    @Published var isConnected = false
    @Published var recentConversations: [WatchConversation] = []
    
    private var wcSession: WCSession?
    
    override init() {
        super.init()
        setupWatchConnectivity()
    }
    
    private func setupWatchConnectivity() {
        guard WCSession.isSupported() else { return }
        wcSession = WCSession.default
        wcSession?.delegate = self
        wcSession?.activate()
    }
    
    func addRecording(_ result: WatchRecordingResult) {
        let conversation = WatchConversation(
            id: UUID().uuidString,
            title: result.url.lastPathComponent,
            date: result.createdAt,
            duration: Int(result.duration)
        )
        recentConversations.insert(conversation, at: 0)
        
        // 同步到 iOS
        sendRecordingToiOS(result)
    }
    
    private func sendRecordingToiOS(_ result: WatchRecordingResult) {
        guard let session = wcSession, session.isReachable else { return }
        
        session.transferFile(result.url, metadata: [
            "duration": result.duration,
            "createdAt": result.createdAt.timeIntervalSince1970
        ])
    }
}

// MARK: - WCSessionDelegate

extension WatchAppState: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            isConnected = activationState == .activated
        }
    }
    
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in
            if let conversations = applicationContext["conversations"] as? [[String: Any]] {
                recentConversations = conversations.compactMap { dict -> WatchConversation? in
                    guard let id = dict["id"] as? String,
                          let title = dict["title"] as? String,
                          let timestamp = dict["date"] as? TimeInterval,
                          let duration = dict["duration"] as? Int else { return nil }
                    return WatchConversation(id: id, title: title, date: Date(timeIntervalSince1970: timestamp), duration: duration)
                }
            }
        }
    }
}

struct WatchConversation: Identifiable {
    let id: String
    let title: String
    let date: Date
    let duration: Int
}
