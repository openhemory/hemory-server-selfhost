//
//  HemoryApp.swift
//  Hemory
//
//  智能音频管理与分析系统
//

import SwiftUI
import UIKit
import os.log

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
            Group {
                if appState.isAuthenticated {
                    MainView()
                        .onAppear {
                            Task { @MainActor in
                                BluetoothLogManager.shared.info("App launched, checking for saved device...")
                                BluetoothManager.shared.tryAutoReconnect()
                            }
                        }
                } else {
                    AuthView()
                }
            }
            .environmentObject(appState)
            .preferredColorScheme(.dark)
        }
    }
}

// MARK: - AppDelegate

class AppDelegate: NSObject, UIApplicationDelegate {
    private let logger = Logger(subsystem: "app.hemory", category: "AppDelegate")
    
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // Initialize WatchConnectivity in AppDelegate for earliest possible activation
        _ = WatchConnectivityService.shared
        logger.info("WatchConnectivityService initialized in AppDelegate")
        
        // Run directory migration (async, non-blocking)
        Task {
            do {
                try await DirectoryMigrationService.shared.migrateIfNeeded()
                logger.info("Directory migration check completed")
            } catch {
                logger.error("Directory migration failed: \(error.localizedDescription)")
            }
        }
        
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
    
    func signOut() async {
        await AuthManager.shared.signOut()
        isAuthenticated = false
        currentUser = nil
    }
}

enum GlobalStatus {
    case idle
    case recording
    case transcribing(progress: Double)
    case syncing
    case conflict(count: Int)
}
