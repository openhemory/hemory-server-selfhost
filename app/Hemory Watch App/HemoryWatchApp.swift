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
        // Initialize RecordingScheduleService early for schedule loading
        RecordingScheduleService.shared.loadSchedule()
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
                        
                        // 统一调度入口：加载规则、注册通知、启动定时器、触发检查
                        RecordingScheduleService.shared.handleSceneActive()
                        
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
                    
                    // 离开前台时停止调度前台定时器 + 触发后台上传
                    if newPhase == .background || newPhase == .inactive {
                        RecordingScheduleService.shared.handleSceneInactive()
                        
                        // 进入后台时立即触发上传队列（利用系统给的短暂后台时间）
                        if !VaultUploader.shared.pendingUploads.isEmpty {
                            LogManager.shared.info(.app, "Scene background: triggering upload queue")
                            VaultUploader.shared.forceRetryAll()
                        }
                        
                        // 有待上传文件时注册后台刷新，系统会定期唤醒 App 继续上传
                        if !VaultUploader.shared.pendingUploads.isEmpty {
                            VaultUploader.shared.scheduleBackgroundUploadRefresh()
                        }
                    }
                }
                .onAppear {
                    setupNotifications()
                }
        }
        .backgroundTask(.appRefresh("recordingScheduleRefresh")) {
            await MainActor.run {
                LogManager.shared.info(.app, "Background app refresh triggered for recording schedule")
                RecordingScheduleService.shared.handleBackgroundRefresh()
            }
        }
        .backgroundTask(.appRefresh("uploadQueueRefresh")) {
            LogManager.shared.info(.app, "Background app refresh triggered for upload queue")
            guard await WatchAuthManager.shared.hasValidToken() else {
                LogManager.shared.info(.app, "Background upload refresh skipped — no valid token")
                return
            }
            await VaultUploader.shared.syncUploadStatus()
            await MainActor.run {
                VaultUploader.shared.forceRetryAll()
                // 还有待上传项时继续注册下一次后台刷新
                if !VaultUploader.shared.pendingUploads.isEmpty {
                    VaultUploader.shared.scheduleBackgroundUploadRefresh()
                }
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
        let notification = response.notification.request
        LogManager.shared.info(.app, "Notification tapped: \(notification.identifier)")
        
        if notification.content.categoryIdentifier == NotificationHelper.resumeCategory {
            LogManager.shared.info(.app, "Resume recording requested from notification")
            shouldResumeRecording = true
        }
        
        // 调度通知处理
        let category = notification.content.categoryIdentifier
        if category == RecordingScheduleService.startCategory || category == RecordingScheduleService.stopCategory {
            let slotIndex = notification.content.userInfo["slotIndex"] as? Int ?? 0
            let action = notification.content.userInfo["action"] as? String ?? ""
            let actionId = response.actionIdentifier
            
            if actionId == UNNotificationDismissActionIdentifier {
                LogManager.shared.info(.app, "Schedule notification dismissed by user")
            } else {
                // 用户点击通知或操作按钮 — 直接触发，绕过防重和时段检查
                LogManager.shared.info(.app, "Schedule notification tapped: action=\(action), slot=\(slotIndex), actionId=\(actionId)")
                if action == "start" {
                    NotificationCenter.default.post(name: .scheduledRecordingStart, object: nil)
                } else if action == "stop" {
                    NotificationCenter.default.post(name: .scheduledRecordingStop, object: nil)
                }
            }
        }
        
        completionHandler()
    }
    
    // Called when notification arrives while app is in foreground
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                               willPresent notification: UNNotification,
                               withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // 调度通知在前台时直接处理，不显示 banner
        let category = notification.request.content.categoryIdentifier
        if category == RecordingScheduleService.startCategory || category == RecordingScheduleService.stopCategory {
            let action = notification.request.content.userInfo["action"] as? String ?? ""
            let slotIndex = notification.request.content.userInfo["slotIndex"] as? Int ?? 0
            LogManager.shared.info(.app, "Schedule notification in foreground: action=\(action), slot=\(slotIndex)")
            RecordingScheduleService.shared.handleScheduleTrigger(action: action, slotIndex: slotIndex)
            completionHandler([])
            return
        }
        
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
        
        let resumeCategory = UNNotificationCategory(
            identifier: Self.resumeCategory,
            actions: [resumeAction],
            intentIdentifiers: [],
            options: []
        )
        
        // 调度通知 categories — 开始和停止各有操作按钮
        let scheduleStartAction = UNNotificationAction(
            identifier: "SCHEDULE_START_ACTION",
            title: "Start Recording",
            options: .foreground
        )
        let scheduleStopAction = UNNotificationAction(
            identifier: "SCHEDULE_STOP_ACTION",
            title: "Stop Recording",
            options: .foreground
        )
        
        let scheduleStartCategory = UNNotificationCategory(
            identifier: RecordingScheduleService.startCategory,
            actions: [scheduleStartAction],
            intentIdentifiers: [],
            options: []
        )
        let scheduleStopCategory = UNNotificationCategory(
            identifier: RecordingScheduleService.stopCategory,
            actions: [scheduleStopAction],
            intentIdentifiers: [],
            options: []
        )
        
        UNUserNotificationCenter.current().setNotificationCategories([resumeCategory, scheduleStartCategory, scheduleStopCategory])
        LogManager.shared.debug(.app, "Notification categories configured")
    }
    
    static func sendResumeNotification() {
        let content = UNMutableNotificationContent()
        content.title = "Recording Paused"
        content.body = "Ready when you are"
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
