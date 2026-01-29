//
//  HemoryWatchApp.swift
//  Hemory Watch App
//
//  Watch App Entry Point - v4.0 Breathing Aura
//  Supports deep link from Complication: himory://record
//

import SwiftUI

@main
struct HemoryWatchApp: App {
    @State private var shouldAutoRecord = false
    @Environment(\.scenePhase) private var scenePhase
    
    // Shared recording view model for scene phase handling
    @StateObject private var recordingViewModel = RecordingViewModel()
    
    init() {
        // Initialize WatchSessionManager early to establish connection with iPhone
        _ = WatchSessionManager.shared
        // Initialize ExtendedRuntimeManager early for background recording
        _ = ExtendedRuntimeManager.shared
    }

    var body: some Scene {
        WindowGroup {
            WatchMainView(shouldAutoRecord: $shouldAutoRecord)
                .environmentObject(recordingViewModel)
                .preferredColorScheme(.dark) // Force dark mode
                .onOpenURL { url in
                    handleDeepLink(url)
                }
                .onChange(of: scenePhase) { oldPhase, newPhase in
                    recordingViewModel.handleScenePhaseChange(to: newPhase)
                    
                    // Ensure WCSession is active when app becomes active
                    if newPhase == .active {
                        print("⌚️ [App] Scene became active, ensuring session is active...")
                        WatchSessionManager.shared.ensureSessionActive()
                    }
                }
        }
    }

    private func handleDeepLink(_ url: URL) {
        // Handle himory://record
        if url.scheme == "himory" && url.host == "record" {
            print("🎙️ Deep link received: auto-start recording")
            shouldAutoRecord = true
        }
    }
}
