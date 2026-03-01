//
//  DebugModeManager.swift
//  Hemory
//
//  全局 Debug 模式管理 — UserDefaults 持久化
//

import SwiftUI

final class DebugModeManager: ObservableObject {
    static let shared = DebugModeManager()
    
    private let key = "hemory_debug_mode_enabled"
    
    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: key) }
    }
    
    private init() {
        self.isEnabled = UserDefaults.standard.bool(forKey: key)
    }
}
