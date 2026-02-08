//
//  SyncStatusIndicator.swift
//  Hemory
//
//  iCloud 同步状态指示器 - 非阻塞式 UI 组件
//

import SwiftUI

struct SyncStatusIndicator: View {
    let status: SyncStatus
    let compact: Bool
    
    init(status: SyncStatus, compact: Bool = false) {
        self.status = status
        self.compact = compact
    }
    
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: iconName)
                .font(.system(size: compact ? 12 : 14))
                .foregroundColor(iconColor)
            
            if !compact {
                Text(statusText)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .opacity(status == .synced ? 0.6 : 1.0)
    }
    
    private var iconName: String {
        switch status {
        case .localOnly:
            return "icloud.slash"
        case .syncing:
            return "icloud.and.arrow.up"
        case .synced:
            return "icloud"
        case .conflict:
            return "exclamationmark.icloud"
        }
    }
    
    private var iconColor: Color {
        switch status {
        case .localOnly:
            return .gray
        case .syncing:
            return .blue
        case .synced:
            return .green
        case .conflict:
            return .orange
        }
    }
    
    private var statusText: String {
        switch status {
        case .localOnly:
            return "本地"
        case .syncing:
            return "同步中"
        case .synced:
            return "已同步"
        case .conflict:
            return "冲突"
        }
    }
}

// MARK: - Animated Syncing Indicator

struct AnimatedSyncIndicator: View {
    @State private var isAnimating = false
    
    var body: some View {
        Image(systemName: "icloud.and.arrow.up")
            .font(.system(size: 14))
            .foregroundColor(.blue)
            .rotationEffect(.degrees(isAnimating ? 360 : 0))
            .animation(
                .linear(duration: 2)
                .repeatForever(autoreverses: false),
                value: isAnimating
            )
            .onAppear {
                isAnimating = true
            }
    }
}

// MARK: - Session Row with Sync Status

struct SessionRowSyncBadge: View {
    let status: SyncStatus
    
    var body: some View {
        if status == .syncing {
            AnimatedSyncIndicator()
        } else if status != .synced {
            SyncStatusIndicator(status: status, compact: true)
        }
        // 已同步状态不显示（避免 UI 干扰）
    }
}

// MARK: - Preview

#Preview("Sync Status Indicators") {
    VStack(spacing: 16) {
        SyncStatusIndicator(status: .localOnly)
        SyncStatusIndicator(status: .syncing)
        SyncStatusIndicator(status: .synced)
        SyncStatusIndicator(status: .conflict)
        
        Divider()
        
        HStack(spacing: 16) {
            SyncStatusIndicator(status: .localOnly, compact: true)
            SyncStatusIndicator(status: .syncing, compact: true)
            SyncStatusIndicator(status: .synced, compact: true)
            SyncStatusIndicator(status: .conflict, compact: true)
        }
        
        Divider()
        
        AnimatedSyncIndicator()
    }
    .padding()
}
