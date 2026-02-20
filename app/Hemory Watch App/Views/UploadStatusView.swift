//
//  UploadStatusView.swift
//  Hemory Watch App
//
//  录音组上传状态详情视图 - 显示当前录音组所有子录音的同步状态和进度
//

import SwiftUI
import WatchKit

struct UploadStatusView: View {
    let groupId: UUID
    @ObservedObject var viewModel: RecordingViewModel
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var authState: WatchAuthState
    
    @ObservedObject private var uploader = VaultUploader.shared
    @State private var isRetrying = false
    @State private var showLogin = false
    
    /// 从 viewModel 实时获取最新的 group 数据
    private var group: RecordingGroup? {
        viewModel.recordingGroups.first { $0.id == groupId }
    }
    
    private var allRecordings: [Recording] {
        group?.allRecordings ?? []
    }
    
    // MARK: - Computed Properties
    
    /// 录音组上传进度 (0.0 ~ 1.0) — 基于文件大小
    private var groupUploadProgress: Double {
        let all = allRecordings
        guard !all.isEmpty else { return 1.0 }
        
        let totalSize = all.reduce(0) { $0 + $1.fileSize }
        guard totalSize > 0 else { return 1.0 }
        
        let uploadedSize = all.filter { $0.uploadStatus == .uploaded }
            .reduce(0) { $0 + $1.fileSize }
        
        return Double(uploadedSize) / Double(totalSize)
    }
    
    /// 是否有失败的子录音
    private var hasFailedUploads: Bool {
        allRecordings.contains { $0.uploadStatus == .failed }
    }
    
    /// 是否全部已上传
    private var allUploaded: Bool {
        groupUploadProgress >= 1.0
    }
    
    /// 当前是否正在上传此组中的某个文件
    private var isCurrentlyUploading: Bool {
        guard let currentFile = uploader.currentUploadFileName else { return false }
        return allRecordings.contains { $0.fileName == currentFile }
    }
    
    /// 组级别状态颜色
    private var groupStatusColor: Color {
        if hasFailedUploads { return .red }
        if allUploaded { return .green }
        if isCurrentlyUploading { return .cyan }
        return .orange
    }
    
    /// 组级别状态图标
    private var groupStatusIcon: String {
        if hasFailedUploads { return "exclamationmark.circle.fill" }
        if allUploaded { return "checkmark.circle.fill" }
        if isCurrentlyUploading { return "arrow.up.circle.fill" }
        return "arrow.up.circle"
    }
    
    /// 组级别状态文字
    private var groupStatusText: String {
        if hasFailedUploads { return "UPLOAD FAILED" }
        if allUploaded { return "ALL UPLOADED" }
        let uploaded = allRecordings.filter { $0.uploadStatus == .uploaded }.count
        return "\(uploaded)/\(allRecordings.count) UPLOADED"
    }
    
    // MARK: - Body
    
    var body: some View {
        ZStack {
            AuraTheme.backgroundGradient
                .edgesIgnoringSafeArea(.all)
            
            ScrollView {
                VStack(spacing: 10) {
                    headerSection
                    statusSection
                    segmentsCard
                    if !allUploaded {
                        retryButton
                    }
                    Spacer(minLength: 20)
                }
            }
        }
        .edgesIgnoringSafeArea(.all)
        .navigationBarHidden(true)
        .toolbar(.hidden)
    }
    
    // MARK: - Sub Views
    
    private var headerSection: some View {
        HStack {
            AuraCornerButton(icon: "chevron.down", color: AuraTheme.lavender) {
                dismiss()
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 30)
    }
    
    private var statusSection: some View {
        VStack(spacing: 6) {
            Image(systemName: groupStatusIcon)
                .font(.system(size: 28))
                .foregroundColor(groupStatusColor.opacity(0.8))
            
            Text(groupStatusText)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(groupStatusColor.opacity(0.9))
            
            // 正在上传时显示实时进度
            if isCurrentlyUploading {
                HStack(spacing: 4) {
                    Text(formatSpeed(uploader.uploadSpeed))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(.cyan.opacity(0.8))
                    Text("·")
                        .foregroundColor(.white.opacity(0.3))
                    Text("\(Int(uploader.uploadProgress * 100))%")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(.cyan.opacity(0.8))
                }
            }
        }
    }
    
    /// 子录音列表卡片
    private var segmentsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SEGMENTS")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(AuraTheme.lavender.opacity(0.6))
            
            ForEach(Array(allRecordings.enumerated()), id: \.element.id) { index, recording in
                segmentRow(index: index, recording: recording)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.05))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(AuraTheme.lavender.opacity(0.2), lineWidth: 1)
        )
        .padding(.horizontal, 12)
    }
    
    private func segmentRow(index: Int, recording: Recording) -> some View {
        let isUploading = uploader.currentUploadFileName == recording.fileName
        
        return HStack(spacing: 8) {
            // Part 编号
            Text("Part \(index + 1)")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white.opacity(0.8))
            
            // 时长
            Text(recording.formattedDuration)
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.4))
            
            Spacer()
            
            // 状态指示
            if isUploading {
                // 正在上传 - 显示进度
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.2), lineWidth: 2)
                        .frame(width: 16, height: 16)
                    Circle()
                        .trim(from: 0, to: uploader.uploadProgress)
                        .stroke(Color.cyan, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .frame(width: 16, height: 16)
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.3), value: uploader.uploadProgress)
                }
            } else {
                Image(systemName: statusIcon(for: recording))
                    .font(.system(size: 14))
                    .foregroundColor(statusColor(for: recording))
            }
        }
        .padding(.vertical, 3)
    }
    
    private func statusIcon(for recording: Recording) -> String {
        switch recording.uploadStatus {
        case .uploaded: return "checkmark.circle.fill"
        case .pending: return "arrow.up.circle"
        case .failed: return "exclamationmark.circle.fill"
        }
    }
    
    private func statusColor(for recording: Recording) -> Color {
        switch recording.uploadStatus {
        case .uploaded: return .green
        case .pending: return .orange.opacity(0.7)
        case .failed: return .red.opacity(0.7)
        }
    }
    
    private var retryButton: some View {
        Button(action: retryGroupUpload) {
            HStack(spacing: 6) {
                if isRetrying {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: AuraTheme.deepBlue))
                        .scaleEffect(0.7)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                }
                Text(isRetrying ? "RETRYING..." : "RETRY ALL")
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundColor(AuraTheme.deepBlue)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(AuraTheme.amber.opacity(0.85))
            .cornerRadius(10)
            .shadow(color: AuraTheme.amber.opacity(0.3), radius: 6)
        }
        .buttonStyle(.plain)
        .disabled(isRetrying)
        .padding(.horizontal, 20)
        .padding(.top, 4)
    }
    
    // MARK: - Actions
    
    private func retryGroupUpload() {
        guard let group = group else { return }
        isRetrying = true
        WKInterfaceDevice.current().play(.click)
        viewModel.retryUploadGroup(group)
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            isRetrying = false
        }
    }
    
    // MARK: - Helpers
    
    private func formatSpeed(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1024 {
            return String(format: "%.0f B/s", bytesPerSec)
        } else if bytesPerSec < 1024 * 1024 {
            return String(format: "%.1f KB/s", bytesPerSec / 1024)
        } else {
            return String(format: "%.1f MB/s", bytesPerSec / (1024 * 1024))
        }
    }
}

#Preview {
    let recording = Recording(
        id: UUID(),
        fileName: "20260217_120000.aac",
        createdAt: Date(),
        duration: 300,
        sampleRate: 16000,
        bitRate: 48000,
        codec: "aac-lc",
        channels: 1,
        fileSize: 1024000,
        crc32: 0,
        uploadStatus: .pending
    )
    let group = RecordingGroup(mainRecording: recording)
    UploadStatusView(groupId: group.id, viewModel: RecordingViewModel())
}
