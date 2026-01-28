//
//  WatchSyncView.swift
//  Hemory
//
//  手表文件同步视图 - 显示手表和手机上的所有文件
//

import SwiftUI

struct WatchSyncView: View {
    @Binding var isPresented: Bool
    @ObservedObject var watchService = WatchConnectivityService.shared
    var safeAreaTop: CGFloat = 0
    
    var body: some View {
        ZStack {
            // 背景
            Color.hemoryBackground.ignoresSafeArea()
            
            // 背景装饰
            backgroundDecorations
            
            VStack(spacing: 0) {
                headerView
                
                // 设备信息栏
                if watchService.canSyncWithWatch {
                    deviceInfoBar
                }
                
                // Sync status bar
                if watchService.isSyncing || watchService.syncError != nil {
                    syncStatusBar
                }
                
                // Content
                if watchService.mergedFiles.isEmpty && !watchService.isSyncing {
                    emptyStateView
                } else {
                    fileListView
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(edges: .bottom)
        .onAppear {
            watchService.refreshConnectionStatus()
            watchService.refreshReceivedFiles()
            // Don't auto-request file list - let user trigger sync manually
            // or continue from existing queue tasks
        }
    }
    
    // MARK: - Background
    private var backgroundDecorations: some View {
        ZStack {
            Circle()
                .fill(Color.hemoryBlue.opacity(0.08))
                .frame(width: 300, height: 300)
                .blur(radius: 100)
                .offset(x: 100, y: -100)
            
            Circle()
                .fill(Color.hemoryPurple.opacity(0.06))
                .frame(width: 250, height: 250)
                .blur(radius: 80)
                .offset(x: -100, y: 200)
        }
    }
    
    // MARK: - Header
    private var headerView: some View {
        HStack {
            // 返回按钮
            GlassButton(icon: "chevron.left") {
                isPresented = false
            }
            
            Spacer()
            
            // 标题和状态
            VStack(spacing: 2) {
                Text("手表文件")
                    .font(HemoryFont.headline())
                    .foregroundColor(.white)
                
                HStack(spacing: 4) {
                    Circle()
                        .fill(watchService.canSyncWithWatch ? Color.hemoryGreen : Color.hemoryGray500)
                        .frame(width: 6, height: 6)
                    Text(watchService.canSyncWithWatch ? "已连接" : "未连接")
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray400)
                }
            }
            
            Spacer()
            
            // 同步按钮
            GlassButton(icon: "arrow.triangle.2.circlepath") {
                if watchService.canSyncWithWatch {
                    watchService.requestFileListFromWatch()
                } else {
                    watchService.refreshReceivedFiles()
                }
            }
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.top, safeAreaTop + HemorySpacing.sm)
        .padding(.bottom, HemorySpacing.sm)
    }
    
    // MARK: - Device Info Bar
    private var deviceInfoBar: some View {
        HStack(spacing: HemorySpacing.lg) {
            // 手表文件数
            HStack(spacing: 6) {
                Image(systemName: "applewatch")
                    .font(.system(size: 12))
                    .foregroundColor(.hemoryGray500)
                Text("\(watchService.watchFiles.count) 个")
                    .font(HemoryFont.small())
                    .foregroundColor(.hemoryGray300)
            }
            
            // 已同步数
            let syncedCount = watchService.mergedFiles.filter { $0.status == .synced }.count
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundColor(.hemoryGreen)
                Text("\(syncedCount) 已同步")
                    .font(HemoryFont.small())
                    .foregroundColor(.hemoryGray300)
            }
            
            // 待同步数
            let unsyncedCount = watchService.mergedFiles.filter { $0.status == .onWatchOnly }.count
            if unsyncedCount > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 12))
                        .foregroundColor(.hemoryYellow)
                    Text("\(unsyncedCount) 待同步")
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray300)
                }
            }
            
            Spacer()
            
            // 刷新按钮 - 会清理队列重新同步
            Button {
                watchService.requestFileListFromWatch()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14))
                    .foregroundColor(.hemoryBlue)
                    .rotationEffect(.degrees(watchService.isSyncing ? 360 : 0))
                    .animation(watchService.isSyncing ? .linear(duration: 1).repeatForever(autoreverses: false) : .default, value: watchService.isSyncing)
            }
            .disabled(watchService.isSyncing)
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.vertical, HemorySpacing.sm)
        .background(Color.white.opacity(0.03))
    }
    
    // MARK: - Sync Status Bar
    private var syncStatusBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                if watchService.isSyncing {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        .scaleEffect(0.8)
                } else if watchService.syncError != nil {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.hemoryYellow)
                        .font(.system(size: 14))
                }
                
                if let error = watchService.syncError {
                    Text(error)
                        .font(HemoryFont.small())
                        .foregroundColor(.white.opacity(0.8))
                } else if let fileName = watchService.currentSyncingFile {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("同步中: \(fileName)")
                            .font(HemoryFont.small())
                            .foregroundColor(.white.opacity(0.8))
                    }
                } else if watchService.isSyncing {
                    Text("准备同步...")
                        .font(HemoryFont.small())
                        .foregroundColor(.white.opacity(0.8))
                }
                
                Spacer()
                
                if watchService.pendingSyncCount > 0 {
                    Text("剩余 \(watchService.pendingSyncCount) 个")
                        .font(HemoryFont.small())
                        .foregroundColor(.white.opacity(0.6))
                }
                
                if watchService.syncError != nil && !watchService.isSyncing {
                    Button {
                        watchService.syncError = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.white.opacity(0.6))
                            .font(.system(size: 16))
                    }
                }
            }
            
            // Progress bar
            if watchService.isSyncing && watchService.currentSyncProgress > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.white.opacity(0.2))
                            .frame(height: 4)
                        
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.hemoryBlue)
                            .frame(width: geo.size.width * watchService.currentSyncProgress, height: 4)
                    }
                }
                .frame(height: 4)
            }
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.vertical, HemorySpacing.sm)
        .background(Color.hemoryBlue.opacity(0.15))
    }
    
    // MARK: - Empty State
    private var emptyStateView: some View {
        VStack(spacing: HemorySpacing.md) {
            Spacer()
            
            Image(systemName: "applewatch.slash")
                .font(.system(size: 64))
                .foregroundColor(.hemoryGray500)
            
            Text("暂无手表文件")
                .font(HemoryFont.headline(18))
                .foregroundColor(.white.opacity(0.8))
            
            Text("点击同步按钮从 Apple Watch\n获取录音文件")
                .font(HemoryFont.body())
                .foregroundColor(.hemoryGray500)
                .multilineTextAlignment(.center)
            
            // 同步按钮
            PrimaryButton(
                title: "从手表同步",
                icon: "arrow.triangle.2.circlepath",
                isLoading: watchService.isSyncing
            ) {
                watchService.requestFileListFromWatch()
            }
            .disabled(!watchService.canSyncWithWatch)
            .opacity(watchService.canSyncWithWatch ? 1 : 0.5)
            .padding(.horizontal, HemorySpacing.xl)
            
            if !watchService.canSyncWithWatch {
                VStack(spacing: 4) {
                    Text("手表未连接")
                        .font(HemoryFont.small())
                        .foregroundColor(.orange.opacity(0.8))
                    
                    Text("配对: \(watchService.isPaired ? "✓" : "✗"), 应用: \(watchService.isWatchAppInstalled ? "✓" : "✗"), 可达: \(watchService.isReachable ? "✓" : "✗")")
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray500)
                }
            }
            
            Spacer()
        }
        .padding(.horizontal, HemorySpacing.md)
    }
    
    // MARK: - File List
    private var fileListView: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: HemorySpacing.xs) {
                ForEach(watchService.mergedFiles) { file in
                    WatchFileRowView(file: file, watchService: watchService)
                }
            }
            .padding(.horizontal, HemorySpacing.md)
            .padding(.vertical, HemorySpacing.sm)
            .padding(.bottom, 100)
        }
    }
    
    // MARK: - Helpers
    private func formatFileSize(_ bytes: Int64) -> String {
        if bytes < 1024 {
            return "\(bytes) B"
        } else if bytes < 1024 * 1024 {
            return String(format: "%.1f KB", Double(bytes) / 1024.0)
        } else {
            return String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0))
        }
    }
}

// MARK: - Watch File Row View
struct WatchFileRowView: View {
    let file: WatchFile
    let watchService: WatchConnectivityService
    
    @State private var showDeleteConfirmation = false
    
    var body: some View {
        HStack(spacing: HemorySpacing.sm) {
            // 文件图标
            ZStack {
                RoundedRectangle(cornerRadius: HemoryRadius.sm)
                    .fill(statusIconBackground)
                    .frame(width: 44, height: 44)
                
                Image(systemName: statusIcon)
                    .font(.system(size: 18))
                    .foregroundColor(statusIconColor)
            }
            
            // 文件信息
            VStack(alignment: .leading, spacing: 4) {
                Text(file.fileName)
                    .font(HemoryFont.body())
                    .foregroundColor(.white)
                    .lineLimit(1)
                
                HStack(spacing: HemorySpacing.sm) {
                    Text(file.formattedSize)
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray500)
                    
                    Text("·")
                        .foregroundColor(.hemoryGray600)
                    
                    Text(file.formattedDate)
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray500)
                }
            }
            
            Spacer()
            
            // 状态标签
            statusLabel
            
            // 删除按钮（仅已同步到手机的文件可删除）
            if file.status == .synced || file.status == .onPhoneOnly {
                GlassButton(icon: "trash", size: 36) {
                    showDeleteConfirmation = true
                }
            }
        }
        .padding(HemorySpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: HemoryRadius.md)
                .fill(Color.white.opacity(0.03))
                .overlay(
                    RoundedRectangle(cornerRadius: HemoryRadius.md)
                        .stroke(Color.white.opacity(0.06), lineWidth: 1)
                )
        )
        .alert("删除文件", isPresented: $showDeleteConfirmation) {
            Button("取消", role: .cancel) { }
            Button("删除", role: .destructive) {
                watchService.deleteReceivedFile(fileName: file.fileName)
            }
        } message: {
            Text("确定要删除 \(file.fileName) 吗？\n此操作仅删除手机上的文件，不会影响手表上的文件。")
        }
    }
    
    // MARK: - Status Helpers
    private var statusIcon: String {
        switch file.status {
        case .synced: return "checkmark.circle.fill"
        case .onWatchOnly: return "applewatch"
        case .onPhoneOnly: return "iphone"
        case .pending: return "clock.arrow.circlepath"
        case .syncing: return "arrow.triangle.2.circlepath"
        case .error: return "exclamationmark.triangle.fill"
        }
    }
    
    private var statusIconColor: Color {
        switch file.status {
        case .synced: return .hemoryGreen
        case .onWatchOnly: return .hemoryYellow
        case .onPhoneOnly: return .hemoryGray400
        case .pending: return .hemoryBlue
        case .syncing: return .hemoryBlue
        case .error: return .hemoryRed
        }
    }
    
    private var statusIconBackground: Color {
        switch file.status {
        case .synced: return Color.hemoryGreen.opacity(0.15)
        case .onWatchOnly: return Color.hemoryYellow.opacity(0.15)
        case .onPhoneOnly: return Color.hemoryGray600.opacity(0.2)
        case .pending: return Color.hemoryBlue.opacity(0.15)
        case .syncing: return Color.hemoryBlue.opacity(0.15)
        case .error: return Color.hemoryRed.opacity(0.15)
        }
    }
    
    @ViewBuilder
    private var statusLabel: some View {
        switch file.status {
        case .synced:
            Text("已同步")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGreen)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.hemoryGreen.opacity(0.15))
                .clipShape(Capsule())
        case .onWatchOnly:
            Text("仅手表")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryYellow)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.hemoryYellow.opacity(0.15))
                .clipShape(Capsule())
        case .onPhoneOnly:
            Text("手表已删除")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray400)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.hemoryGray600.opacity(0.3))
                .clipShape(Capsule())
        case .pending:
            Text("等待同步")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryBlue)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.hemoryBlue.opacity(0.15))
                .clipShape(Capsule())
        case .syncing:
            Text("同步中")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryBlue)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.hemoryBlue.opacity(0.15))
                .clipShape(Capsule())
        case .error:
            Text("同步失败")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryRed)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.hemoryRed.opacity(0.15))
                .clipShape(Capsule())
        }
    }
}

#Preview {
    WatchSyncView(isPresented: .constant(true))
}
