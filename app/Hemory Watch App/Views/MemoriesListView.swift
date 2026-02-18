//
//  MemoriesListView.swift
//  Hemory Watch App
//
//  v4.0 Memories list with new theme
//  Shows grouped recordings (main + segments combined)
//

import SwiftUI

struct MemoriesListView: View {
    @ObservedObject var viewModel: RecordingViewModel
    @Binding var selectedRecordingIndex: Int?
    @Binding var showSettings: Bool
    var onBack: (() -> Void)?
    
    @EnvironmentObject var authState: WatchAuthState
    @ObservedObject private var uploader = VaultUploader.shared
    
    // Selected group for detail view
    @State private var selectedGroup: RecordingGroup?
    // 标记：登录成功后自动同步
    @State private var pendingSyncAfterLogin = false

    var body: some View {
        ZStack {
            // Background - 填满整个屏幕
            AuraTheme.backgroundGradient
                .ignoresSafeArea()

            // 主内容
            VStack(spacing: 0) {
                // 固定 Header
                HStack {
                    AuraCornerButton(icon: "chevron.down", color: AuraTheme.lavender) {
                        onBack?()
                    }

                    Spacer()

                    Text("MEMORIES")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(1)
                        .foregroundColor(AuraTheme.lavender.opacity(0.8))

                    Spacer()

                    // Placeholder for balance
                    Color.clear
                        .frame(width: 28, height: 28)
                }
                .padding(.horizontal, 12)
                .padding(.top, 30)
                .padding(.bottom, 6)

                // 滚动内容区域
                ScrollView {
                    VStack(spacing: 8) {
                        // Refresh button - 刷新前先登录（Tier 3）
                        Button(action: {
                            if authState.requireValidToken(prompt: "登录以同步上传状态") {
                                Task {
                                    await viewModel.syncUploadStatus()
                                    // 同步完状态后，触发队列上传
                                    await MainActor.run {
                                        VaultUploader.shared.forceRetryAll()
                                    }
                                }
                            } else {
                                pendingSyncAfterLogin = true
                            }
                        }) {
                            HStack(spacing: 6) {
                                if viewModel.isSyncingUploadStatus {
                                    ProgressView()
                                        .progressViewStyle(CircularProgressViewStyle(tint: AuraTheme.lavender))
                                        .scaleEffect(0.7)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 12, weight: .medium))
                                }
                                Text(viewModel.isSyncingUploadStatus ? "Syncing..." : "Sync Upload")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .foregroundColor(AuraTheme.lavender.opacity(0.9))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(AuraTheme.lavender.opacity(0.1))
                            .cornerRadius(8)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(AuraTheme.lavender.opacity(0.3), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.isSyncingUploadStatus)
                        
                        // 上传进度指示器 — 后台正在上传时显示
                        if uploader.currentUploadFileName != nil {
                            VStack(spacing: 4) {
                                // 进度条
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        RoundedRectangle(cornerRadius: 2)
                                            .fill(Color.white.opacity(0.1))
                                            .frame(height: 3)
                                        RoundedRectangle(cornerRadius: 2)
                                            .fill(Color.cyan.opacity(0.8))
                                            .frame(width: geo.size.width * uploader.uploadProgress, height: 3)
                                            .animation(.linear(duration: 0.3), value: uploader.uploadProgress)
                                    }
                                }
                                .frame(height: 3)
                                
                                // 状态信息
                                HStack(spacing: 0) {
                                    Text("Uploading")
                                        .font(.system(size: 9))
                                        .foregroundColor(.cyan.opacity(0.8))
                                    Spacer()
                                    Text(formatUploadSpeed(uploader.uploadSpeed))
                                        .font(.system(size: 9, design: .monospaced))
                                        .foregroundColor(.cyan.opacity(0.7))
                                    Text(" · ")
                                        .font(.system(size: 9))
                                        .foregroundColor(.white.opacity(0.3))
                                    Text("\(Int(uploader.uploadProgress * 100))%")
                                        .font(.system(size: 9, design: .monospaced))
                                        .foregroundColor(.cyan.opacity(0.7))
                                    Text(" · ")
                                        .font(.system(size: 9))
                                        .foregroundColor(.white.opacity(0.3))
                                    Text("\(uploader.pendingUploads.count) left")
                                        .font(.system(size: 9))
                                        .foregroundColor(.white.opacity(0.5))
                                }
                            }
                            .padding(.horizontal, 4)
                        }
                        
                        if viewModel.recordingGroups.isEmpty {
                            // Empty state
                            VStack(spacing: 12) {
                                Circle()
                                    .fill(AuraTheme.lavender.opacity(0.2))
                                    .frame(width: 40, height: 40)
                                    .overlay(
                                        Circle()
                                            .fill(AuraTheme.amber.opacity(0.5))
                                            .frame(width: 16, height: 16)
                                    )

                                Text("No memories yet")
                                    .font(.system(size: 13))
                                    .foregroundColor(.white.opacity(0.4))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 30)
                        } else {
                            // Recording groups list
                            ForEach(viewModel.recordingGroups) { group in
                                MemoryGroupRow(
                                    groupId: group.id,
                                    viewModel: viewModel,
                                    onTap: {
                                        selectedGroup = group
                                    },
                                    onDelete: {
                                        viewModel.deleteRecordingGroup(group)
                                    }
                                )
                            }
                        }

                        // Settings button
                        Button(action: { showSettings = true }) {
                            Text("Settings")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(AuraTheme.lavender.opacity(0.9))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(AuraTheme.lavender.opacity(0.15))
                                .cornerRadius(10)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(AuraTheme.lavender.opacity(0.3), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 8)
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
            }
        }
        .gesture(
            DragGesture(minimumDistance: 30)
                .onEnded { value in
                    // Swipe down to go back
                    if value.translation.height > 30 {
                        onBack?()
                    }
                }
        )
        .sheet(isPresented: Binding(
            get: { selectedGroup != nil },
            set: { if !$0 { selectedGroup = nil } }
        )) {
            if let group = selectedGroup {
                AuraPlaybackDetailView(
                    groupId: group.id,
                    viewModel: viewModel,
                    onDelete: {
                        viewModel.deleteRecordingGroup(group)
                        selectedGroup = nil
                    }
                )
            }
        }
        .onChange(of: authState.hasValidToken) { _, hasToken in
            // 登录成功后自动同步状态，然后触发上传
            if hasToken && pendingSyncAfterLogin {
                pendingSyncAfterLogin = false
                Task {
                    await viewModel.syncUploadStatus()
                    await MainActor.run {
                        VaultUploader.shared.forceRetryAll()
                    }
                }
            }
        }
    }
    
    // MARK: - Helpers
    
    private func formatUploadSpeed(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1024 {
            return String(format: "%.0f B/s", bytesPerSec)
        } else if bytesPerSec < 1024 * 1024 {
            return String(format: "%.1f KB/s", bytesPerSec / 1024)
        } else {
            return String(format: "%.1f MB/s", bytesPerSec / (1024 * 1024))
        }
    }
}

// MARK: - Memory Group Row (displays grouped recordings)
struct MemoryGroupRow: View {
    let groupId: UUID
    @ObservedObject var viewModel: RecordingViewModel
    var onTap: () -> Void
    var onDelete: () -> Void

    @State private var offset: CGFloat = 0
    @State private var showDelete = false
    @ObservedObject var uploader = VaultUploader.shared

    private let deleteWidth: CGFloat = 60
    
    /// 从 viewModel 实时获取最新的 group 数据（而非快照）
    private var group: RecordingGroup? {
        viewModel.recordingGroups.first { $0.id == groupId }
    }
    
    /// 计算录音组上传进度 (0.0 ~ 1.0) — 基于文件大小
    private var groupUploadProgress: Double {
        guard let group = group else { return 1.0 }
        let all = group.allRecordings
        guard !all.isEmpty else { return 1.0 }
        
        let totalSize = all.reduce(0) { $0 + $1.fileSize }
        guard totalSize > 0 else { return 1.0 }
        
        let uploadedSize = all.filter { $0.uploadStatus == .uploaded }
            .reduce(0) { $0 + $1.fileSize }
        
        return Double(uploadedSize) / Double(totalSize)
    }
    
    /// 是否有失败的子录音
    private var hasFailedUploads: Bool {
        group?.allRecordings.contains { $0.uploadStatus == .failed } ?? false
    }
    
    /// 当前是否正在上传此组中的某个文件
    private var isCurrentlyUploading: Bool {
        guard let group = group, let currentFile = uploader.currentUploadFileName else { return false }
        return group.allRecordings.contains { $0.fileName == currentFile }
    }
    
    /// 正在上传时的实时进度（结合分块进度和已完成子录音的文件大小）
    private var activeUploadProgress: Double {
        guard let group = group else { return 0 }
        let all = group.allRecordings
        guard !all.isEmpty else { return 1.0 }
        
        let totalSize = all.reduce(0) { $0 + $1.fileSize }
        guard totalSize > 0 else { return 1.0 }
        
        let uploadedSize = all.filter { $0.uploadStatus == .uploaded }
            .reduce(0) { $0 + $1.fileSize }
        
        // 当前正在上传的文件贡献部分进度（按文件大小加权）
        if isCurrentlyUploading,
           let currentRecording = all.first(where: { $0.fileName == uploader.currentUploadFileName }) {
            let currentFileContribution = Double(currentRecording.fileSize) * uploader.uploadProgress
            return (Double(uploadedSize) + currentFileContribution) / Double(totalSize)
        }
        
        return Double(uploadedSize) / Double(totalSize)
    }

    var body: some View {
        if let group = group {
            ZStack(alignment: .trailing) {
                // Delete button (behind)
                if showDelete {
                    Button(action: {
                        withAnimation {
                            onDelete()
                        }
                    }) {
                        Text("Delete")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white)
                            .frame(width: deleteWidth, height: 46)
                            .background(Color(red: 0.78, green: 0.31, blue: 0.31))
                            .cornerRadius(10)
                    }
                    .buttonStyle(.plain)
                }

                // Main content
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(formatRecordingTime(group.mainRecording.createdAt))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(AuraTheme.amber.opacity(0.9))

                        HStack(spacing: 4) {
                            Text("• \(formatDuration(group.totalDuration))")
                                .font(.system(size: 11))
                                .foregroundColor(.white.opacity(0.5))
                            
                            // Show segment count if there are segments
                            if group.totalCount > 1 {
                                Text("(\(group.totalCount) parts)")
                                    .font(.system(size: 10))
                                    .foregroundColor(AuraTheme.lavender.opacity(0.6))
                            }
                        }
                    }

                    Spacer()
                    
                    // Upload status indicator（直接用圆形进度条展示上传进度，无额外进度条）
                    Group {
                        if hasFailedUploads {
                            // 有失败的子录音 - 显示红色感叹号
                            Image(systemName: "exclamationmark.circle.fill")
                                .foregroundColor(.red.opacity(0.7))
                                .font(.system(size: 16))
                        } else if groupUploadProgress >= 1.0 {
                            // 全部已上传 - 绿色对勾
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                                .font(.system(size: 16))
                        } else {
                            // 上传中或待上传 - 圆形进度条（含实时分块进度）
                            ZStack {
                                Circle()
                                    .stroke(Color.white.opacity(0.2), lineWidth: 2)
                                    .frame(width: 20, height: 20)
                                
                                Circle()
                                    .trim(from: 0, to: isCurrentlyUploading ? activeUploadProgress : groupUploadProgress)
                                    .stroke(
                                        isCurrentlyUploading ? Color.cyan : (groupUploadProgress > 0 ? Color.blue : Color.orange),
                                        style: StrokeStyle(lineWidth: 2, lineCap: .round)
                                    )
                                    .frame(width: 20, height: 20)
                                    .rotationEffect(.degrees(-90))
                                    .animation(.linear(duration: 0.3), value: activeUploadProgress)
                                    .animation(.linear(duration: 0.3), value: groupUploadProgress)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.05))
                .cornerRadius(10)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(AuraTheme.lavender.opacity(0.2), lineWidth: 1)
                )
                .offset(x: offset)
                .gesture(
                    DragGesture(minimumDistance: 20)
                        .onChanged { value in
                            if value.translation.width < 0 {
                                offset = max(value.translation.width, -deleteWidth)
                            } else if showDelete {
                                offset = min(0, -deleteWidth + value.translation.width)
                            }
                        }
                        .onEnded { value in
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                if value.translation.width < -30 {
                                    offset = -deleteWidth
                                    showDelete = true
                                } else {
                                    offset = 0
                                    showDelete = false
                                }
                            }
                        }
                )
                .onTapGesture {
                    if showDelete {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            offset = 0
                            showDelete = false
                        }
                    } else {
                        onTap()
                    }
                }
            }
        }
    }

    private func formatRecordingTime(_ date: Date) -> String {
        let calendar = Calendar.current

        if calendar.isDateInToday(date) {
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            return "Today \(formatter.string(from: date))"
        } else if calendar.isDateInYesterday(date) {
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            return "Yesterday \(formatter.string(from: date))"
        } else {
            let formatter = DateFormatter()
            formatter.dateFormat = "M/d HH:mm"
            return formatter.string(from: date)
        }
    }

    private func formatDuration(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        } else {
            return String(format: "%d:%02d", minutes, secs)
        }
    }
}

#Preview {
    MemoriesListView(
        viewModel: RecordingViewModel(),
        selectedRecordingIndex: .constant(nil),
        showSettings: .constant(false)
    )
}
