//
//  WatchSyncView.swift
//  Hemory
//
//  手表文件同步视图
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
            
            VStack(spacing: 0) {
                headerView
                
                // Sync status bar
                if watchService.isSyncing || watchService.syncError != nil {
                    syncStatusBar
                }
                
                // Content
                if watchService.receivedFiles.isEmpty && !watchService.isSyncing {
                    emptyStateView
                } else {
                    fileListView
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(edges: .bottom)
        .onAppear {
            watchService.refreshReceivedFiles()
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
    
    // MARK: - Sync Status Bar
    private var syncStatusBar: some View {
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
            } else if let fileName = watchService.syncingFileName {
                Text("同步中: \(fileName)")
                    .font(HemoryFont.small())
                    .foregroundColor(.white.opacity(0.8))
            } else {
                Text("获取文件列表...")
                    .font(HemoryFont.small())
                    .foregroundColor(.white.opacity(0.8))
            }
            
            Spacer()
            
            if !watchService.pendingFiles.isEmpty {
                Text("剩余 \(watchService.pendingFiles.count) 个")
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
        .padding(.horizontal, HemorySpacing.md)
        .padding(.vertical, 10)
        .background(watchService.syncError != nil ? Color.orange.opacity(0.3) : Color.hemoryBlue.opacity(0.3))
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
        ScrollView {
            LazyVStack(spacing: HemorySpacing.sm) {
                ForEach(watchService.receivedFiles) { file in
                    WatchFileRowView(file: file, watchService: watchService)
                }
            }
            .padding(.horizontal, HemorySpacing.md)
            .padding(.vertical, HemorySpacing.md)
        }
    }
}

// MARK: - Watch File Row View
struct WatchFileRowView: View {
    let file: WatchReceivedFile
    let watchService: WatchConnectivityService
    
    @State private var showDeleteConfirmation = false
    
    var body: some View {
        HStack(spacing: 12) {
            // 文件图标
            ZStack {
                Circle()
                    .fill(Color.hemoryBlue.opacity(0.15))
                    .frame(width: 44, height: 44)
                Image(systemName: "waveform")
                    .font(.system(size: 18))
                    .foregroundColor(.hemoryBlue)
            }
            
            // 文件信息
            VStack(alignment: .leading, spacing: 4) {
                Text(file.fileName)
                    .font(HemoryFont.body())
                    .foregroundColor(.white)
                    .lineLimit(1)
                
                HStack(spacing: 8) {
                    Text(file.formattedSize)
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray500)
                    
                    Text("•")
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray600)
                    
                    Text(file.formattedDate)
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray500)
                }
            }
            
            Spacer()
            
            // 删除按钮
            GlassButton(icon: "trash", size: 36) {
                showDeleteConfirmation = true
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
            Text("确定要删除 \(file.fileName) 吗？")
        }
    }
}

#Preview {
    WatchSyncView(isPresented: .constant(true))
}
