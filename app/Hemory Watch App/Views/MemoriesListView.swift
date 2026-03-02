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
    // 标记：登录成功后自动刷新上传状态
    @State private var pendingRefreshAfterLogin = false
    /// 认证失败后禁止自动弹出登录，改为手动触发
    @State private var authAutoLoginDisabled = false
    // Wi-Fi Only upload setting
    @AppStorage("wifiOnlyUpload") private var wifiOnlyUpload = false
    @State private var showCellularAlert = false
    // 懒加载：当前显示的录音数量
    @State private var displayCount: Int = 10
    /// 每次加载更多的数量
    private let pageSize: Int = 10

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
                        Button(action: triggerRefreshUpload) {
                            HStack(spacing: 6) {
                                if viewModel.isRefreshingUploadStatus {
                                    ProgressView()
                                        .progressViewStyle(CircularProgressViewStyle(tint: AuraTheme.lavender))
                                        .scaleEffect(0.7)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 12, weight: .medium))
                                }
                                Text(viewModel.isRefreshingUploadStatus ? "Uploading..." : "Upload")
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
                        .disabled(viewModel.isRefreshingUploadStatus)
                        
                        // 认证失败时显示手动重新登录按钮
                        if isAuthFailed {
                            Button(action: manualReLogin) {
                                HStack(spacing: 6) {
                                    Image(systemName: "person.crop.circle.badge.exclamationmark")
                                        .font(.system(size: 12, weight: .medium))
                                    Text("Re-login")
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .foregroundColor(.red.opacity(0.9))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(Color.red.opacity(0.1))
                                .cornerRadius(8)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(Color.red.opacity(0.3), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                        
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
                            // Recording groups list (懒加载：只显示前 displayCount 条)
                            let visibleGroups = Array(viewModel.recordingGroups.prefix(displayCount))
                            ForEach(visibleGroups) { group in
                                MemoryGroupRow(
                                    group: group,
                                    currentUploadFileName: uploader.currentUploadFileName,
                                    currentUploadProgress: uploader.uploadProgress,
                                    onTap: {
                                        selectedGroup = group
                                    },
                                    onDelete: {
                                        viewModel.deleteRecordingGroup(group)
                                    }
                                )
                            }
                            
                            // "加载更多" 按钮（如果还有未显示的录音）
                            if displayCount < viewModel.recordingGroups.count {
                                Button(action: loadMore) {
                                    HStack(spacing: 6) {
                                        Image(systemName: "arrow.down.circle")
                                            .font(.system(size: 12, weight: .medium))
                                        Text("Load More (\(viewModel.recordingGroups.count - displayCount) left)")
                                            .font(.system(size: 11, weight: .medium))
                                    }
                                    .foregroundColor(AuraTheme.lavender.opacity(0.7))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(AuraTheme.lavender.opacity(0.08))
                                    .cornerRadius(8)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(AuraTheme.lavender.opacity(0.2), lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                                .padding(.top, 4)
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
        .onAppear {
            // 进入隐私界面时做 Apple 验证，同时顺便刷新 token
            _ = authState.requireAppleLoginAndRefreshToken(prompt: "登录以查看您的录音")
            
            // 每次进入列表，如果没有在上传，尝试触发上传队列
            if uploader.currentUploadFileName == nil && !uploader.pendingUploads.isEmpty {
                triggerRefreshUpload()
            }
        }
        .onChange(of: authState.hasValidToken) { _, hasToken in
            // 登录成功后自动刷新上传状态，然后触发上传
            if hasToken && pendingRefreshAfterLogin {
                pendingRefreshAfterLogin = false
                authAutoLoginDisabled = false
                Task {
                    await viewModel.refreshUploadStatus()
                    await MainActor.run {
                        VaultUploader.shared.forceRetryAll()
                    }
                }
            }
            // 登录失败（sheet 关闭但 token 仍无效）→ 禁用自动弹出登录
            if !hasToken && !authState.showAuthSheet && pendingRefreshAfterLogin {
                authAutoLoginDisabled = true
                pendingRefreshAfterLogin = false
            }
        }
        .onChange(of: authState.showAuthSheet) { _, isShowing in
            // 登录 sheet 被关闭但 token 仍无效 → 首次失败后禁用自动登录
            if !isShowing && !authState.hasValidToken && pendingRefreshAfterLogin {
                authAutoLoginDisabled = true
                pendingRefreshAfterLogin = false
            }
        }
        .alert("Cellular Upload", isPresented: $showCellularAlert) {
            Button("Continue") {
                VaultUploader.shared.allowCellularOnce = true
                doTriggerUpload()
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("You're on cellular data. Continue uploading?")
        }
    }
    
    // MARK: - Helpers
    
    /// 上传器是否因认证失败而暂停
    private var isAuthFailed: Bool {
        if case .failed(let error) = uploader.status,
           error.contains("Authentication") || error.contains("Not logged in") {
            return true
        }
        return false
    }
    
    private func loadMore() {
        displayCount = min(displayCount + pageSize, viewModel.recordingGroups.count)
    }
    
    private func triggerRefreshUpload() {
        // Wi-Fi Only 模式下蜂窝网络弹出确认
        if wifiOnlyUpload && !uploader.isWiFi {
            showCellularAlert = true
            return
        }
        doTriggerUpload()
    }
    
    private func doTriggerUpload() {
        // 认证失败且已禁用自动登录时，不弹出登录 sheet，让用户手动点击 Re-login
        if authAutoLoginDisabled && !authState.hasValidToken {
            return
        }
        if authState.requireValidToken(prompt: "登录以刷新上传状态") {
            Task {
                await viewModel.refreshUploadStatus()
                await MainActor.run {
                    VaultUploader.shared.forceRetryAll()
                }
            }
        } else {
            pendingRefreshAfterLogin = true
        }
    }
    
    /// 手动触发重新登录（认证失败后用户点击）
    private func manualReLogin() {
        authAutoLoginDisabled = false
        pendingRefreshAfterLogin = true
        authState.authPromptText = "重新登录以恢复上传"
        authState.authLocalOnly = false
        authState.showAuthSheet = true
    }
    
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
    let group: RecordingGroup
    /// 当前正在上传的文件名（从父视图传入，避免每个 row 都监听 uploader）
    let currentUploadFileName: String?
    /// 当前上传进度 0.0~1.0（仅当 currentUploadFileName 属于本组时有意义）
    let currentUploadProgress: Double
    var onTap: () -> Void
    var onDelete: () -> Void

    @State private var offset: CGFloat = 0
    @State private var showDelete = false

    private let deleteWidth: CGFloat = 60
    
    /// 计算录音组上传进度 (0.0 ~ 1.0) — 基于文件大小
    private var groupUploadProgress: Double {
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
        group.allRecordings.contains { $0.uploadStatus == .failed }
    }
    
    /// 当前是否正在上传此组中的某个文件
    private var isCurrentlyUploading: Bool {
        guard let currentFile = currentUploadFileName else { return false }
        return group.allRecordings.contains { $0.fileName == currentFile }
    }
    
    /// 正在上传时的实时进度（结合分块进度和已完成子录音的文件大小）
    private var activeUploadProgress: Double {
        let all = group.allRecordings
        guard !all.isEmpty else { return 1.0 }
        
        let totalSize = all.reduce(0) { $0 + $1.fileSize }
        guard totalSize > 0 else { return 1.0 }
        
        let uploadedSize = all.filter { $0.uploadStatus == .uploaded }
            .reduce(0) { $0 + $1.fileSize }
        
        // 当前正在上传的文件贡献部分进度（按文件大小加权）
        if isCurrentlyUploading,
           let currentRecording = all.first(where: { $0.fileName == currentUploadFileName }) {
            let currentFileContribution = Double(currentRecording.fileSize) * currentUploadProgress
            return (Double(uploadedSize) + currentFileContribution) / Double(totalSize)
        }
        
        return Double(uploadedSize) / Double(totalSize)
    }

    var body: some View {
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
                    Text(Self.formatRecordingTime(group.mainRecording.createdAt))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(AuraTheme.amber.opacity(0.9))

                    HStack(spacing: 4) {
                        Text("• \(Self.formatDuration(group.totalDuration))")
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
                
                // Upload status indicator
                uploadStatusIcon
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
    
    // MARK: - Upload Status Icon (extracted to reduce body complexity)
    
    @ViewBuilder
    private var uploadStatusIcon: some View {
        if hasFailedUploads {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundColor(.red.opacity(0.7))
                .font(.system(size: 16))
        } else if groupUploadProgress >= 1.0 {
            Image(systemName: "checkmark.circle.fill")
                .foregroundColor(.green)
                .font(.system(size: 16))
        } else {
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

    // MARK: - Formatters (static to avoid repeated allocation)
    
    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
    
    private static let dateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d HH:mm"
        return f
    }()
    
    static func formatRecordingTime(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return "Today \(timeFormatter.string(from: date))"
        } else if calendar.isDateInYesterday(date) {
            return "Yesterday \(timeFormatter.string(from: date))"
        } else {
            return dateTimeFormatter.string(from: date)
        }
    }

    static func formatDuration(_ seconds: Int) -> String {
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
