//
//  AuraPlaybackDetailView.swift
//  Hemory Watch App
//
//  v4.0 Playback detail view
//

import SwiftUI
import AVFoundation

struct AuraPlaybackDetailView: View {
    let groupId: UUID
    @ObservedObject var viewModel: RecordingViewModel
    var onDelete: (() -> Void)?
    @Environment(\.dismiss) var dismiss
    @StateObject private var player = AuraAudioPlayer()
    @ObservedObject private var uploader = VaultUploader.shared
    
    @State private var currentSegmentIndex: Int = 0
    @State private var showUploadStatus = false
    
    /// 从 viewModel 实时获取最新的 group 数据（而非快照）
    private var group: RecordingGroup? {
        viewModel.recordingGroups.first { $0.id == groupId }
    }
    
    private var allRecordings: [Recording] {
        group?.allRecordings ?? []
    }
    
    private var currentRecording: Recording? {
        guard currentSegmentIndex < allRecordings.count else { return group?.mainRecording }
        return allRecordings[currentSegmentIndex]
    }
    
    private var currentRecordingURL: URL? {
        guard let rec = currentRecording else { return nil }
        return viewModel.getRecordingURL(for: rec)
    }
    
    private var totalDuration: Int {
        group?.totalDuration ?? 0
    }
    
    private var segmentCount: Int {
        group?.totalCount ?? 0
    }
    
    private var cumulativeTimeOffset: Int {
        var offset = 0
        for i in 0..<currentSegmentIndex {
            if i < allRecordings.count {
                offset += Int(allRecordings[i].duration)
            }
        }
        return offset
    }
    
    private var globalCurrentTime: Int {
        cumulativeTimeOffset + player.currentTime
    }
    
    private var canGoPrevious: Bool {
        currentSegmentIndex > 0
    }
    
    private var canGoNext: Bool {
        currentSegmentIndex < allRecordings.count - 1
    }
    
    /// 当前录音组上传进度 (0.0 ~ 1.0) — 基于文件大小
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
    
    /// 当前是否正在上传此组中的某个文件
    private var isCurrentlyUploading: Bool {
        guard let currentFile = uploader.currentUploadFileName else { return false }
        return allRecordings.contains { $0.fileName == currentFile }
    }
    
    /// 正在上传时的实时进度（基于文件大小加权）
    private var activeUploadProgress: Double {
        let all = allRecordings
        guard !all.isEmpty else { return 1.0 }
        
        let totalSize = all.reduce(0) { $0 + $1.fileSize }
        guard totalSize > 0 else { return 1.0 }
        
        let uploadedSize = all.filter { $0.uploadStatus == .uploaded }
            .reduce(0) { $0 + $1.fileSize }
        
        if isCurrentlyUploading,
           let currentRecording = all.first(where: { $0.fileName == uploader.currentUploadFileName }) {
            let currentFileContribution = Double(currentRecording.fileSize) * uploader.uploadProgress
            return (Double(uploadedSize) + currentFileContribution) / Double(totalSize)
        }
        
        return Double(uploadedSize) / Double(totalSize)
    }

    var body: some View {
        GeometryReader { geometry in
            let screenSize = min(geometry.size.width, geometry.size.height)

            ZStack {
                AuraTheme.backgroundGradient
                    .edgesIgnoringSafeArea(.all)

                if let group = group, let currentRecording = currentRecording, let currentURL = currentRecordingURL {
                    VStack(spacing: 0) {
                        HStack {
                            AuraCornerButton(icon: "chevron.down", color: AuraTheme.lavender) {
                                player.stop()
                                dismiss()
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 30)

                        VStack(spacing: 3) {
                            Text(formatDateTime(currentRecording.createdAt))
                                .font(.system(size: screenSize * 0.075, weight: .medium))
                                .foregroundColor(AuraTheme.amber.opacity(0.9))

                            Text("Part \(currentSegmentIndex + 1)/\(segmentCount)")
                                .font(.system(size: screenSize * 0.05, weight: .medium))
                                .foregroundColor(AuraTheme.lavender.opacity(segmentCount > 1 ? 0.8 : 0.5))
                        }
                        .padding(.top, 10)

                        Spacer()

                        AuraPlaybackControls(
                            isPlaying: $player.isPlaying,
                            currentTime: $player.currentTime,
                            duration: Int(currentRecording.duration),
                            screenSize: screenSize,
                            hasMultipleSegments: segmentCount > 1,
                            canGoPrevious: canGoPrevious,
                            canGoNext: canGoNext,
                            currentSegmentIndex: currentSegmentIndex,
                            totalSegments: segmentCount,
                            onPlayPause: {
                                if player.isPlaying {
                                    player.pause()
                                } else {
                                    player.play(url: currentURL)
                                }
                            },
                            onPreviousSegment: {
                                if canGoPrevious {
                                    let wasPlaying = player.isPlaying
                                    player.stop()
                                    currentSegmentIndex -= 1
                                    if wasPlaying, let url = currentRecordingURL {
                                        player.play(url: url)
                                    }
                                }
                            },
                            onNextSegment: {
                                if canGoNext {
                                    let wasPlaying = player.isPlaying
                                    player.stop()
                                    currentSegmentIndex += 1
                                    if wasPlaying, let url = currentRecordingURL {
                                        player.play(url: url)
                                    }
                                }
                            }
                        )

                        Spacer()

                        AuraDurationDisplay(
                            currentTime: globalCurrentTime,
                            duration: totalDuration,
                            segmentInfo: (current: currentSegmentIndex + 1, total: segmentCount, segmentTime: player.currentTime, segmentDuration: Int(currentRecording.duration)),
                            isPlaying: player.isPlaying,
                            screenSize: screenSize
                        )
                        .padding(.bottom, 10)

                        HStack {
                            AuraCornerButton(
                                icon: "trash",
                                color: Color(red: 0.78, green: 0.39, blue: 0.39)
                            ) {
                                player.stop()
                                onDelete?()
                                dismiss()
                            }

                            Spacer()
                            
                            // Upload status indicator (group-level, 实时进度)
                            if hasFailedUploads {
                                // 有失败 - 红色感叹号
                                AuraCornerButton(
                                    icon: "exclamationmark.circle.fill",
                                    color: .red.opacity(0.7)
                                ) {
                                    showUploadStatus = true
                                }
                            } else if groupUploadProgress >= 1.0 {
                                // 全部已上传 - 绿色对勾
                                AuraCornerButton(
                                    icon: "checkmark.circle.fill",
                                    color: .green
                                ) {
                                    showUploadStatus = true
                                }
                            } else {
                                // 上传中或待上传 - 圆形进度条（含实时分块进度）
                                Button(action: { showUploadStatus = true }) {
                                    ZStack {
                                        Circle()
                                            .stroke(Color.white.opacity(0.2), lineWidth: 2.5)
                                            .frame(width: 24, height: 24)
                                        
                                        Circle()
                                            .trim(from: 0, to: isCurrentlyUploading ? activeUploadProgress : groupUploadProgress)
                                            .stroke(
                                                isCurrentlyUploading ? Color.cyan : (groupUploadProgress > 0 ? Color.blue : Color.orange),
                                                style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                                            )
                                            .frame(width: 24, height: 24)
                                            .rotationEffect(.degrees(-90))
                                            .animation(.linear(duration: 0.3), value: activeUploadProgress)
                                            .animation(.linear(duration: 0.3), value: groupUploadProgress)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 30)
                    }
                } else {
                    // Group not found (deleted)
                    VStack {
                        Text("Recording not found")
                            .foregroundColor(.white.opacity(0.5))
                        Button("Close") {
                            dismiss()
                        }
                        .foregroundColor(AuraTheme.lavender)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .edgesIgnoringSafeArea(.all)
        .navigationBarHidden(true)
        .onDisappear {
            player.stop()
        }
        .onChange(of: player.didFinishPlaying) { _, finished in
            if finished && canGoNext {
                currentSegmentIndex += 1
                if let url = currentRecordingURL {
                    player.play(url: url)
                }
            }
        }
        .sheet(isPresented: $showUploadStatus) {
            UploadStatusView(groupId: groupId, viewModel: viewModel)
        }
    }

    private func formatDateTime(_ date: Date) -> String {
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
}

// MARK: - Playback Controls
struct AuraPlaybackControls: View {
    @Binding var isPlaying: Bool
    @Binding var currentTime: Int
    let duration: Int
    let screenSize: CGFloat
    var hasMultipleSegments: Bool = false
    var canGoPrevious: Bool = false
    var canGoNext: Bool = false
    var currentSegmentIndex: Int = 0
    var totalSegments: Int = 1
    let onPlayPause: () -> Void
    let onPreviousSegment: () -> Void
    let onNextSegment: () -> Void

    private var progress: CGFloat {
        guard duration > 0 else { return 0 }
        return CGFloat(currentTime) / CGFloat(duration)
    }

    var body: some View {
        let ringSize = screenSize * 0.32
        let buttonSize = screenSize * 0.22
        let skipSize = screenSize * 0.17

        HStack(spacing: screenSize * 0.06) {
            Button(action: onPreviousSegment) {
                Image(systemName: "chevron.left")
                    .font(.system(size: screenSize * 0.045, weight: .semibold))
                    .foregroundColor(canGoPrevious ? AuraTheme.lavender.opacity(0.9) : AuraTheme.lavender.opacity(0.3))
            }
            .frame(width: skipSize, height: skipSize)
            .background(AuraTheme.lavender.opacity(0.15))
            .clipShape(Circle())
            .overlay(
                Circle()
                    .stroke(AuraTheme.lavender.opacity(0.3), lineWidth: 1)
            )
            .buttonStyle(.plain)
            .disabled(!canGoPrevious)

            ZStack {
                Circle()
                    .stroke(AuraTheme.lavender.opacity(0.2), lineWidth: 2)
                    .frame(width: ringSize, height: ringSize)

                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(AuraTheme.amber.opacity(0.8), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .frame(width: ringSize, height: ringSize)
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.3), value: progress)

                Button(action: onPlayPause) {
                    ZStack {
                        if isPlaying {
                            HStack(spacing: buttonSize * 0.1) {
                                RoundedRectangle(cornerRadius: 1)
                                    .fill(AuraTheme.deepBlue)
                                    .frame(width: buttonSize * 0.12, height: buttonSize * 0.4)
                                RoundedRectangle(cornerRadius: 1)
                                    .fill(AuraTheme.deepBlue)
                                    .frame(width: buttonSize * 0.12, height: buttonSize * 0.4)
                            }
                        } else {
                            PlayIcon()
                                .fill(AuraTheme.deepBlue)
                                .frame(width: buttonSize * 0.3, height: buttonSize * 0.35)
                                .offset(x: buttonSize * 0.03)
                        }
                    }
                    .frame(width: buttonSize, height: buttonSize)
                    .background(AuraTheme.amber.opacity(0.85))
                    .clipShape(Circle())
                    .shadow(color: AuraTheme.amber.opacity(0.3), radius: 10)
                }
                .buttonStyle(.plain)
            }

            Button(action: onNextSegment) {
                Image(systemName: "chevron.forward")
                    .font(.system(size: screenSize * 0.045, weight: .semibold))
                    .foregroundColor(canGoNext ? AuraTheme.lavender.opacity(0.9) : AuraTheme.lavender.opacity(0.3))
            }
            .frame(width: skipSize, height: skipSize)
            .background(AuraTheme.lavender.opacity(0.15))
            .clipShape(Circle())
            .overlay(
                Circle()
                    .stroke(AuraTheme.lavender.opacity(0.3), lineWidth: 1)
            )
            .buttonStyle(.plain)
            .disabled(!canGoNext)
        }
    }
}

struct PlayIcon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Duration Display
struct AuraDurationDisplay: View {
    let currentTime: Int
    let duration: Int
    var segmentInfo: (current: Int, total: Int, segmentTime: Int, segmentDuration: Int)?
    let isPlaying: Bool
    let screenSize: CGFloat

    var body: some View {
        VStack(spacing: 2) {
            if isPlaying || currentTime > 0 {
                Text("\(formatTime(currentTime)) / \(formatTime(duration))")
                    .font(.system(size: screenSize * 0.07, weight: .medium, design: .rounded))
                    .foregroundColor(AuraTheme.amber.opacity(0.9))
                    .monospacedDigit()
            } else {
                Text(formatTime(duration))
                    .font(.system(size: screenSize * 0.07, weight: .medium, design: .rounded))
                    .foregroundColor(AuraTheme.amber.opacity(0.9))
                    .monospacedDigit()
            }
            
            if let info = segmentInfo {
                if info.total > 1 {
                    Text("Part \(info.current)/\(info.total): \(formatTime(info.segmentTime))/\(formatTime(info.segmentDuration))")
                        .font(.system(size: screenSize * 0.04))
                        .foregroundColor(AuraTheme.lavender.opacity(0.7))
                        .monospacedDigit()
                } else {
                    Text("Part 1/1")
                        .font(.system(size: screenSize * 0.04))
                        .foregroundColor(AuraTheme.lavender.opacity(0.5))
                }
            }
        }
    }

    private func formatTime(_ seconds: Int) -> String {
        let mins = seconds / 60
        let secs = seconds % 60

        if seconds < 60 {
            return "\(seconds)s"
        } else if seconds < 3600 {
            return String(format: "%d:%02d", mins, secs)
        } else {
            let hours = seconds / 3600
            let mins = (seconds % 3600) / 60
            let secs = seconds % 60
            return String(format: "%d:%02d:%02d", hours, mins, secs)
        }
    }
}

#Preview {
    let recording = Recording(
        id: UUID(),
        fileName: "rec_20260128_120000.m4a",
        createdAt: Date(),
        duration: 924,
        sampleRate: 16000,
        bitRate: 48000,
        codec: "aac-lc",
        channels: 1,
        fileSize: 924000,
        crc32: 0
    )
    let group = RecordingGroup(mainRecording: recording)
    AuraPlaybackDetailView(
        groupId: group.id,
        viewModel: RecordingViewModel()
    )
}
