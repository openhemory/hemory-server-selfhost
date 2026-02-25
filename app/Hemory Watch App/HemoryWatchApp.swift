//
//  HemoryWatchApp.swift
//  Hemory Watch App
//
//  Watch App Entry Point - v4.0 Breathing Aura
//  Supports deep link from Complication: himory://record
//

import SwiftUI
import UserNotifications

@main
struct HemoryWatchApp: App {
    @State private var shouldAutoRecord = false
    @Environment(\.scenePhase) private var scenePhase
    
    // Shared recording view model for scene phase handling
    @StateObject private var recordingViewModel = RecordingViewModel()
    
    // Notification delegate
    @StateObject private var notificationDelegate = NotificationDelegate()
    
    // Auth state for three-tier authentication
    @StateObject private var authState = WatchAuthState()
    
    init() {
        // Initialize LogManager first
        _ = LogManager.shared
        LogManager.shared.info(.app, "Hemory Watch App starting...")
        
        // Initialize WatchSessionManager early for auth token receiving from iPhone
        _ = WatchSessionManager.shared
        // Initialize ExtendedRuntimeManager early for background recording
        _ = ExtendedRuntimeManager.shared
    }

    var body: some Scene {
        WindowGroup {
            WatchMainView(shouldAutoRecord: $shouldAutoRecord)
                .environmentObject(recordingViewModel)
                .environmentObject(notificationDelegate)
                .environmentObject(authState)
                .preferredColorScheme(.dark) // Force dark mode
                .onOpenURL { url in
                    handleDeepLink(url)
                }
                .sheet(isPresented: $authState.showAuthSheet) {
                    WatchAuthView(promptText: authState.authPromptText, localOnly: authState.authLocalOnly)
                        .environmentObject(authState)
                }
                .onChange(of: scenePhase) { oldPhase, newPhase in
                    recordingViewModel.handleScenePhaseChange(to: newPhase)
                    
                    // Ensure WCSession is active when app becomes active
                    if newPhase == .active {
                        LogManager.shared.info(.app, "Scene became active")
                        WatchSessionManager.shared.ensureSessionActive()
                        
                        // Check if we should resume recording from notification
                        if notificationDelegate.shouldResumeRecording {
                            notificationDelegate.shouldResumeRecording = false
                            LogManager.shared.info(.app, "Resuming recording from notification tap")
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                                recordingViewModel.startRecording()
                            }
                        }
                        
                        // 进入前台时延迟触发上传同步，避免与 UI 渲染争抢内存
                        if !recordingViewModel.isRecording {
                            Task {
                                // 等待 UI 完成首帧渲染后再触发网络操作
                                try? await Task.sleep(nanoseconds: 8_000_000_000) // 8s
                                guard !Task.isCancelled else { return }
                                guard await WatchAuthManager.shared.hasValidToken() else { return }
                                LogManager.shared.info(.app, "Scene active: triggering upload status refresh (deferred)")
                                await VaultUploader.shared.syncUploadStatus()
                                await MainActor.run {
                                    VaultUploader.shared.forceRetryAll()
                                }
                            }
                        }
                    }
                }
                .onAppear {
                    setupNotifications()
                }
        }
    }

    private func handleDeepLink(_ url: URL) {
        // Handle himory://record
        if url.scheme == "himory" && url.host == "record" {
            LogManager.shared.info(.app, "Deep link received: auto-start recording")
            shouldAutoRecord = true
        }
    }
    
    private func setupNotifications() {
        // Request notification permission
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            if granted {
                LogManager.shared.info(.app, "Notification permission granted")
            } else {
                LogManager.shared.warning(.app, "Notification permission denied: \(error?.localizedDescription ?? "unknown")")
            }
        }
        
        // Setup notification categories
        NotificationHelper.setupCategories()
        
        // Set delegate
        UNUserNotificationCenter.current().delegate = notificationDelegate
    }
}

// MARK: - Notification Delegate

class NotificationDelegate: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published var shouldResumeRecording = false
    
    // Called when notification is tapped
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                               didReceive response: UNNotificationResponse,
                               withCompletionHandler completionHandler: @escaping () -> Void) {
        LogManager.shared.info(.app, "Notification tapped: \(response.notification.request.identifier)")
        
        if response.notification.request.content.categoryIdentifier == NotificationHelper.resumeCategory {
            LogManager.shared.info(.app, "Resume recording requested from notification")
            shouldResumeRecording = true
        }
        
        completionHandler()
    }
    
    // Called when notification arrives while app is in foreground
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                               willPresent notification: UNNotification,
                               withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // Show notification even when app is in foreground
        completionHandler([.banner, .sound])
    }
}

// MARK: - Notification Helper

struct NotificationHelper {
    static let resumeCategory = "RESUME_RECORDING"
    static let resumeAction = "RESUME_ACTION"
    static let resumeNotificationID = "resume-recording-notification"
    
    static func setupCategories() {
        let resumeAction = UNNotificationAction(
            identifier: Self.resumeAction,
            title: "Resume",
            options: .foreground
        )
        
        let category = UNNotificationCategory(
            identifier: Self.resumeCategory,
            actions: [resumeAction],
            intentIdentifiers: [],
            options: []
        )
        
        UNUserNotificationCenter.current().setNotificationCategories([category])
        LogManager.shared.debug(.app, "Notification categories configured")
    }
    
    static func sendResumeNotification() {
        let content = UNMutableNotificationContent()
        content.title = "Recording Interrupted"
        content.body = "Tap to resume recording"
        content.sound = .default
        content.categoryIdentifier = Self.resumeCategory
        
        let request = UNNotificationRequest(
            identifier: Self.resumeNotificationID,
            content: content,
            trigger: nil  // 立即发送
        )
        
        UNUserNotificationCenter.current().add(request) { error in
            if let error = error {
                LogManager.shared.error(.app, "Notification send failed: \(error.localizedDescription)")
            } else {
                LogManager.shared.info(.app, "Resume notification sent")
            }
        }
    }
    
    static func cancelResumeNotification() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.resumeNotificationID])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.resumeNotificationID])
        LogManager.shared.debug(.app, "Resume notification cancelled")
    }
}
