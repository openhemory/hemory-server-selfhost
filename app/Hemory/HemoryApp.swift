//
//  HemoryApp.swift
//  Hemory
//
//  智能音频管理与分析系统
//

import SwiftUI

@main
struct HemoryApp: App {
    @StateObject private var appState = AppState()
    
    var body: some Scene {
        WindowGroup {
            MainView()
                .environmentObject(appState)
                .preferredColorScheme(.dark)
        }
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
