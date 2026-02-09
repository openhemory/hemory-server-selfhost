//
//  HemoryApp.swift
//  Hemory
//
//  智能音频管理与分析系统
//

import SwiftUI
import UIKit
import os.log
import Network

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
            .task {
                // Wait for token clear to complete before checking auth status
                // This prevents race condition where AppState reads auth before tokens are cleared
                await appDelegate.tokenClearTask?.value
                await appState.checkAuthStatus()
            }
            .alert("网络已恢复", isPresented: $appState.showNetworkRecoveryPrompt) {
                Button("登录") {
                    appState.exitOfflineMode()
                }
                Button("继续离线", role: .cancel) { }
            } message: {
                Text("检测到网络连接已恢复，是否登录以使用完整功能？")
            }
        }
    }
}

// MARK: - AppDelegate

class AppDelegate: NSObject, UIApplicationDelegate {
    private let logger = Logger(subsystem: "app.hemory", category: "AppDelegate")
    
    // Expose token clear task so AppState can wait for it to complete
    var tokenClearTask: Task<Void, Never>?
    
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // 安全策略：每次启动清空认证 token，强制用户重新通过 Apple ID 验证
        // Store task reference so AppState can wait for completion before reading auth status
        tokenClearTask = Task {
            await AuthManager.shared.clearTokensOnLaunch()
        }
        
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
    @Published var isOfflineMode = false
    @Published var currentUser: User?
    @Published var globalStatus: GlobalStatus = .idle
    @Published var showNetworkRecoveryPrompt = false  // 网络恢复提示标志
    
    private var networkMonitor: NWPathMonitor?
    private var isNetworkAvailable = true
    private var authInvalidationObserver: Any?
    private var networkRecoveryObserver: Any?
    
    init() {
        // Don't check auth status immediately in init
        // Wait for AppDelegate's tokenClearTask to complete first
        // This is now handled by .task modifier in HemoryApp body
        startNetworkMonitoring()
        
        // 监听 401 导致的认证失效通知 → 立即回到登录页
        authInvalidationObserver = NotificationCenter.default.addObserver(
            forName: .authSessionInvalidated,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.isAuthenticated = false
            self?.isOfflineMode = false
            self?.currentUser = nil
        }
        
        // 监听离线模式下的网络恢复通知 → 提示用户可以登录
        networkRecoveryObserver = NotificationCenter.default.addObserver(
            forName: .networkRecoveredInOfflineMode,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // 网络恢复后，显示提示让用户选择是否登录
            // 不强制退出离线模式，避免中断用户流程
            self?.showNetworkRecoveryPrompt = true
        }
    }
    
    deinit {
        if let observer = authInvalidationObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = networkRecoveryObserver {
            NotificationCenter.default.removeObserver(observer)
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
        isOfflineMode = false
        currentUser = nil
    }
    
    /// 进入离线模式（Face ID/Touch ID 验证通过后调用）
    func enterOfflineMode() {
        isAuthenticated = true
        isOfflineMode = true
        currentUser = nil
    }
    
    /// 退出离线模式
    func exitOfflineMode() {
        isAuthenticated = false
        isOfflineMode = false
        currentUser = nil
    }
    
    // MARK: - Network Monitoring (for offline mode recovery prompt)
    
    private func startNetworkMonitoring() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                let wasUnavailable = !(self?.isNetworkAvailable ?? true)
                self?.isNetworkAvailable = (path.status == .satisfied)
                
                // 离线模式下网络恢复时，通知 UI 可以提示用户登录
                if wasUnavailable && path.status == .satisfied && self?.isOfflineMode == true {
                    NotificationCenter.default.post(name: .networkRecoveredInOfflineMode, object: nil)
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "app.hemory.appstate.network"))
        networkMonitor = monitor
    }
}

enum GlobalStatus {
    case idle
    case recording
    case transcribing(progress: Double)
    case syncing
    case conflict(count: Int)
}

// MARK: - Notifications

extension Notification.Name {
    static let networkRecoveredInOfflineMode = Notification.Name("networkRecoveredInOfflineMode")
}
