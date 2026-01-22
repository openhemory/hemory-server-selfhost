//
//  HemoryApp.swift
//  Hemory
//
//  智能音频管理与分析系统
//

import SwiftUI
import UIKit

@main
struct HemoryApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var appState = AppState()
    
    init() {
        // Initialize WatchConnectivity early to establish connection
        _ = WatchConnectivityService.shared
    }
    
    var body: some Scene {
        WindowGroup {
            MainView()
                .environmentObject(appState)
                .preferredColorScheme(.dark)
                .onAppear {
                    // App 启动时尝试自动重连录音卡
                    Task { @MainActor in
                        BluetoothLogManager.shared.info("App launched, checking for saved device...")
                        BluetoothManager.shared.tryAutoReconnect()
                    }
                }
        }
    }
}

// MARK: - AppDelegate

class AppDelegate: NSObject, UIApplicationDelegate {
    
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // Initialize WatchConnectivity in AppDelegate for earliest possible activation
        _ = WatchConnectivityService.shared
        print("[App] WatchConnectivityService initialized in AppDelegate")
        
        BackgroundTaskManager.shared.registerBackgroundTasks()
        return true
    }
    
    func applicationDidEnterBackground(_ application: UIApplication) {
        BackgroundTaskManager.shared.handleAppDidEnterBackground()
    }
    
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping @Sendable () -> Void
    ) {
        BackgroundURLSessionManager.shared.handleEventsForBackgroundURLSession(
            identifier: identifier,
            completionHandler: completionHandler
        )
    }
}

/// 全局应用状态
@MainActor
class AppState: ObservableObject {
    @Published var isAuthenticated = false
    @Published var currentUser: User?
    @Published var globalStatus: GlobalStatus = .idle
    
    init() {
        Task {
            await checkAuthStatus()
        }
    }
    
    func checkAuthStatus() async {
        isAuthenticated = await AuthManager.shared.isAuthenticated()
        if isAuthenticated {
            currentUser = await AuthManager.shared.getCurrentUser()
        }
    }
}

enum GlobalStatus {
    case idle
    case recording
    case transcribing(progress: Double)
    case syncing
    case conflict(count: Int)
}
