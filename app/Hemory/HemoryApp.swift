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
import AuthenticationServices
import LocalAuthentication

@main
struct HemoryApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var appState = AppState()
    
    init() {
        // Register network log interceptor for all URLSession.shared requests
        NetworkLogInterceptor.register()
        // Initialize WatchConnectivity early to establish connection
        _ = WatchConnectivityService.shared
    }
    
    // MARK: - Router Unavailable Handlers
    
    /// 用户选择离线模式：Face ID 验证 → 进入离线模式
    private func handleRouterUnavailableOfflineMode() {
        guard let credential = appState.pendingAppleCredential else { return }
        
        let context = LAContext()
        context.localizedCancelTitle = "取消"
        
        context.evaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics,
            localizedReason: "验证身份以浏览离线数据"
        ) { success, error in
            DispatchQueue.main.async {
                if success {
                    Task {
                        let user = await AuthManager.shared.enterOfflineModeWithCredential(credential)
                        // 先确保用户数据目录存在，再重初始化服务
                        await FileSystemService.shared.setupBaseDirectories()
                        appState.enterOfflineMode(user: user)
                    }
                }
                // 验证失败或取消：不做任何操作，用户留在登录页
            }
        }
    }
    
    // MARK: - Incoming URL / File Share Handling
    
    private func handleIncomingURL(_ url: URL) {
        // himory:// scheme
        if url.scheme == "himory" {
            switch url.host {
            case "import-audio":
                appState.pendingImportAction = .audio(fileURL: nil)
            case "import-subtitle":
                appState.pendingImportAction = .subtitle(fileURL: nil)
            default:
                break
            }
            return
        }
        
        // File URL from system share / "Open In"
        if url.isFileURL {
            let ext = url.pathExtension.lowercased()
            let audioExtensions = ["m4a", "mp3", "aac", "wav", "aiff", "mp4", "mov"]
            let subtitleExtensions = ["srt", "txt", "md"]
            
            if audioExtensions.contains(ext) {
                appState.pendingImportAction = .audio(fileURL: url)
            } else if subtitleExtensions.contains(ext) {
                appState.pendingImportAction = .subtitle(fileURL: url)
            }
        }
    }
    
    /// 用户选择重试：重新调用 router 登录
    private func handleRouterUnavailableRetry() {
        guard let credential = appState.pendingAppleCredential else { return }
        
        Task {
            do {
                _ = try await AuthManager.shared.signInWithApple(credential: credential)
                await appState.checkAuthStatus()
            } catch AuthError.routerUnavailable {
                // 仍然不可用，再次提示
                appState.showRouterUnavailablePrompt = true
            } catch {
                // 其他错误（身份被拒等），清除 pending credential
                appState.pendingAppleCredential = nil
            }
        }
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
                            if !appState.isOfflineMode {
                                Task { await UserConfigService.shared.syncFromVault() }
                            }
                        }
                } else {
                    AuthView()
                }
            }
            .environmentObject(appState)
            .onOpenURL { url in
                handleIncomingURL(url)
            }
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
            .alert("服务器暂时不可用", isPresented: $appState.showRouterUnavailablePrompt) {
                Button("离线模式") {
                    handleRouterUnavailableOfflineMode()
                }
                Button("重试") {
                    handleRouterUnavailableRetry()
                }
            } message: {
                Text("是否以离线模式浏览本地数据？")
            }
            .fullScreenCover(isPresented: $appState.showVaultSetupWizard) {
                VaultSetupWizardView {
                    appState.isVaultBound = true
                    appState.showVaultSetupWizard = false
                }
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
        // 启动时恢复会话：检查已保存的 token，有效则直接进入
        tokenClearTask = Task {
            await AuthManager.shared.restoreSessionOnLaunch()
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

    func applicationDidBecomeActive(_ application: UIApplication) {
        iPhoneVaultUploader.shared.resumePendingUploadsIfNeeded(trigger: "applicationDidBecomeActive")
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
    @Published var isVaultBound = false
    @Published var showVaultSetupWizard = false
    @Published var currentUser: User?
    @Published var globalStatus: GlobalStatus = .idle
    @Published var showNetworkRecoveryPrompt = false  // 网络恢复提示标志
    @Published var showRouterUnavailablePrompt = false // router 不可用时的离线模式提示
    @Published var pendingImportAction: ImportAction? = nil
    
    /// Apple Sign In 成功但 router 失败时，临时保存 credential 供离线模式使用
    var pendingAppleCredential: ASAuthorizationAppleIDCredential?
    
    private var networkMonitor: NWPathMonitor?
    private var isNetworkAvailable = true
    private var authInvalidationObserver: Any?
    private var networkRecoveryObserver: Any?
    private var watchSignOutObserver: Any?
    
    init() {
        // Don't check auth status immediately in init
        // Wait for AppDelegate's tokenClearTask to complete first
        // This is now handled by .task modifier in HemoryApp body
        startNetworkMonitoring()
        
        // 监听 401 导致的认证失效通知 → 关停队列并回到登录页
        authInvalidationObserver = NotificationCenter.default.addObserver(
            forName: .authSessionInvalidated,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // 离线模式下忽略 token 失效通知，避免被踢回登录页
            guard self?.isOfflineMode != true else { return }
            
            // 同步捕获当前用户目录，同步删除持久化文件（不动内存状态）
            // 内存队列的清理交给后续 reinitialize()（新用户登录时调用）
            let currentDir = UserDirectoryBindingService.shared.getCurrentUserDirectory()
            TaskQueueService.deletePersistenceFile(userDirectory: currentDir)
            SyncQueueService.deletePersistenceFile(userDirectory: currentDir)
            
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
            self?.showNetworkRecoveryPrompt = true
        }
        
        // 监听 Watch 发来的退出登录通知
        watchSignOutObserver = NotificationCenter.default.addObserver(
            forName: .watchRequestedSignOut,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self, self.isAuthenticated else { return }
            Task { @MainActor in
                await self.signOutFromWatch()
            }
        }
    }
    
    deinit {
        if let observer = authInvalidationObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = networkRecoveryObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = watchSignOutObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }
    
    func checkAuthStatus() async {
        isAuthenticated = await AuthManager.shared.isAuthenticated()
        if isAuthenticated {
            currentUser = await AuthManager.shared.getCurrentUser()
            isVaultBound = await AuthManager.shared.isVaultBound
            // 登录成功但未绑定 Vault → 展示向导
            if !isVaultBound && !isOfflineMode {
                showVaultSetupWizard = true
            }
            // 账号切换后重新初始化单例服务
            await reinitializeServices()
        }
    }
    
    func signOut() async {
        // 先关停后台队列，防止旧账号任务继续执行（只停止，不恢复）
        await TaskQueueService.shared.shutdown()
        await SyncQueueService.shared.shutdown()
        
        // 通知 Watch 退出
        WatchConnectivityService.shared.syncSignOutToWatch()
        
        await AuthManager.shared.signOut()
        isAuthenticated = false
        isOfflineMode = false
        currentUser = nil
    }
    
    /// Watch 发起的退出（不再反向通知 Watch，避免循环）
    private func signOutFromWatch() async {
        await TaskQueueService.shared.shutdown()
        await SyncQueueService.shared.shutdown()
        
        await AuthManager.shared.signOut()
        isAuthenticated = false
        isOfflineMode = false
        currentUser = nil
    }
    
    /// 进入离线模式（Face ID/Touch ID 验证通过后调用）
    func enterOfflineMode(user: User? = nil) {
        isAuthenticated = true
        isOfflineMode = true
        currentUser = user
        pendingAppleCredential = nil
        
        // 账号切换后重新初始化单例服务
        Task {
            await reinitializeServices()
        }
    }
    
    /// 退出离线模式
    func exitOfflineMode() {
        isAuthenticated = false
        isOfflineMode = false
        currentUser = nil
    }
    
    /// 重新初始化单例服务（账号切换时调用）
    private func reinitializeServices() async {
        await LocalSearchService.shared.reinitialize()
        await TaskQueueService.shared.reinitialize()
        await SyncQueueService.shared.reinitialize()
        // TODO: daily-timeline change 完成后启用
        // await TimelineService.shared.cleanExpiredCache()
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

// MARK: - Import Action

enum ImportAction: Equatable {
    case audio(fileURL: URL?)
    case subtitle(fileURL: URL?)
}

// MARK: - Notifications

extension Notification.Name {
    static let networkRecoveredInOfflineMode = Notification.Name("networkRecoveredInOfflineMode")
}
