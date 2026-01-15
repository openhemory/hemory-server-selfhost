//
//  GlobalStatusBar.swift
//  Hemory
//
//  全局状态栏组件 (P0)
//

import SwiftUI

struct GlobalStatusBar: View {
    let status: MainView.GlobalStatus
    var progress: Double = 0
    var conflictCount: Int = 0
    var onAction: () -> Void = {}
    var onDismiss: () -> Void = {}
    
    var body: some View {
        HStack(spacing: 12) {
            // Status Icon
            statusIcon
            
            // Status Info
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(statusMessage)
                        .font(HemoryFont.caption())
                        .foregroundColor(.white)
                    
                    if showProgress && progress > 0 {
                        Text("\(Int(progress))%")
                            .font(HemoryFont.small())
                            .foregroundColor(.hemoryGray400)
                    }
                }
                
                // Progress Bar
                if showProgress {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color.white.opacity(0.1))
                                .frame(height: 4)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(statusColor)
                                .frame(width: geo.size.width * progress / 100, height: 4)
                        }
                    }
                    .frame(height: 4)
                }
            }
            
            Spacer()
            
            // Action Button
            if let actionLabel = actionLabel {
                Button(action: onAction) {
                    HStack(spacing: 4) {
                        Text(actionLabel)
                            .font(HemoryFont.small())
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10))
                    }
                    .foregroundColor(statusColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(statusColor.opacity(0.2))
                    .cornerRadius(HemoryRadius.full)
                }
            }
            
            // Dismiss Button
            if status != .recording {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12))
                        .foregroundColor(.hemoryGray400)
                        .frame(width: 24, height: 24)
                }
            }
        }
        .padding(HemorySpacing.md)
        .background(statusColor.opacity(0.2))
        .overlay(
            RoundedRectangle(cornerRadius: HemoryRadius.lg)
                .stroke(statusColor.opacity(0.3), lineWidth: 1)
        )
        .cornerRadius(HemoryRadius.lg)
    }
    
    // MARK: - Status Icon
    @ViewBuilder
    private var statusIcon: some View {
        Group {
            switch status {
            case .idle:
                EmptyView()
            case .recording:
                Image(systemName: "mic.fill")
                    .foregroundColor(statusColor)
            case .transcribing:
                Image(systemName: "doc.text.fill")
                    .foregroundColor(statusColor)
            case .syncing:
                Image(systemName: "arrow.triangle.2.circlepath")
                    .foregroundColor(statusColor)
                    .rotationEffect(.degrees(360))
                    .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: status)
            case .conflict:
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(statusColor)
            }
        }
        .font(.system(size: 16))
        .opacity(status == .recording ? 1 : 1)
        .animation(status == .recording ? .easeInOut(duration: 0.5).repeatForever() : .default, value: status)
    }
    
    // MARK: - Computed Properties
    private var statusColor: Color {
        switch status {
        case .idle: return .clear
        case .recording: return .hemoryRed
        case .transcribing: return .hemoryBlue
        case .syncing: return .cyan
        case .conflict: return .hemoryYellow
        }
    }
    
    private var statusMessage: String {
        switch status {
        case .idle: return ""
        case .recording: return "录音中..."
        case .transcribing: return "正在转录..."
        case .syncing: return "同步中..."
        case .conflict: return "\(conflictCount)个同步冲突待解决"
        }
    }
    
    private var showProgress: Bool {
        switch status {
        case .transcribing, .syncing: return true
        default: return false
        }
    }
    
    private var actionLabel: String? {
        switch status {
        case .recording: return "查看"
        case .transcribing: return "查看"
        case .conflict: return "解决"
        default: return nil
        }
    }
}

#Preview {
    VStack(spacing: 16) {
        GlobalStatusBar(status: .recording)
        GlobalStatusBar(status: .transcribing, progress: 45)
        GlobalStatusBar(status: .syncing, progress: 70)
        GlobalStatusBar(status: .conflict, conflictCount: 2)
    }
    .padding()
    .background(Color.hemoryBackground)
}
