//
//  iPhoneRecordingsView.swift
//  Hemory
//
//  iPhone 录音统一列表 — 录制 + 导入混合显示，可展开子段，点击播放
//

import SwiftUI

// MARK: - Unified Session Model

enum SessionSource: String {
    case recorded = "录制"
    case imported = "导入"
}

struct UnifiedSession: Identifiable {
    let id: String
    let sessionId: String
    let startTime: Date
    let source: SessionSource
    let segments: [UnifiedSegment]
    let originalFileName: String?
    
    var totalDuration: Int {
        segments.compactMap(\.duration).reduce(0, +)
    }
    
    var totalSize: Int64 {
        segments.compactMap(\.fileSize).reduce(0, +)
    }
}

struct UnifiedSegment: Identifiable {
    let id: String
    let segmentIndex: Int
    let fileName: String
    let createdAt: Date
    let duration: Int?
    let fileSize: Int64?
    let status: String
}

// MARK: - View

struct iPhoneRecordingsView: View {
    @Binding var isPresented: Bool
    var safeAreaTop: CGFloat = 0
    
    @State private var allSessions: [UnifiedSession] = []
    @State private var displayedCount: Int = 20
    @State private var isLoading = true
    @State private var expandedSessionIds: Set<String> = []
    @State private var sessionToDelete: UnifiedSession?
    @State private var showDeleteConfirm = false
    @ObservedObject private var player = AudioPlayerService.shared
    @ObservedObject private var uploader = iPhoneVaultUploader.shared
    @State private var playingFileName: String?
    
    private let pageSize = 20
    
    private var sessions: [UnifiedSession] {
        Array(allSessions.prefix(displayedCount))
    }
    
    private let fileManager = FileManager.default
    
    private var audioDirectory: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
        return docs.appendingPathComponent("Hemory/users/\(dirName)/audio/iphone", isDirectory: true)
    }
    
    var body: some View {
        ZStack {
            Color.hemoryBackground.ignoresSafeArea()
            backgroundDecorations
            
            VStack(spacing: 0) {
                headerView
                
                if isLoading {
                    Spacer()
                    ProgressView().tint(.hemoryBlue)
                    Spacer()
                } else if allSessions.isEmpty {
                    emptyView
                } else {
                    fileListView
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(edges: .bottom)
        .onAppear { loadSessions() }
        .alert("确认删除", isPresented: $showDeleteConfirm) {
            Button("删除", role: .destructive) {
                if let session = sessionToDelete {
                    deleteSession(session)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            if let session = sessionToDelete {
                Text("将删除 \(session.sessionId) 的所有音频文件和元数据，此操作不可恢复。")
            }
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
            GlassButton(icon: "chevron.left") {
                isPresented = false
            }
            Spacer()
            VStack(spacing: 2) {
                Text("iPhone 录音")
                    .font(HemoryFont.headline())
                    .foregroundColor(.white)
                let recordedCount = allSessions.filter { $0.source == .recorded }.count
                let importedCount = allSessions.filter { $0.source == .imported }.count
                Text("\(recordedCount) 录制 · \(importedCount) 导入")
                    .font(HemoryFont.small())
                    .foregroundColor(.hemoryGray400)
            }
            Spacer()
            GlassButton(icon: "arrow.clockwise") {
                uploader.forceRetryAll()
                loadSessions()
            }
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.top, safeAreaTop + HemorySpacing.sm)
        .padding(.bottom, HemorySpacing.sm)
    }
    
    // MARK: - File List
    private var fileListView: some View {
        List {
            // Upload status bar
            if uploader.pendingCount > 0 {
                uploadStatusBar
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: HemorySpacing.xs, leading: HemorySpacing.md, bottom: HemorySpacing.xs, trailing: HemorySpacing.md))
            }

            ForEach(sessions) { session in
                sessionRow(session)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            if player.isPlaying {
                                player.stop()
                            }
                            playingFileName = nil
                            sessionToDelete = session
                            showDeleteConfirm = true
                        } label: {
                            Image(systemName: "trash")
                        }
                        .tint(.red)
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: HemorySpacing.xs / 2, leading: HemorySpacing.md, bottom: HemorySpacing.xs / 2, trailing: HemorySpacing.md))
                    .onAppear {
                        if session.id == sessions.last?.id && displayedCount < allSessions.count {
                            displayedCount += pageSize
                        }
                    }
            }
            
            if displayedCount < allSessions.count {
                HStack {
                    Spacer()
                    ProgressView().tint(.hemoryBlue)
                    Spacer()
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }
    
    // MARK: - Session Row
    private func sessionRow(_ session: UnifiedSession) -> some View {
        VStack(spacing: 0) {
            // Main row
            HStack(spacing: HemorySpacing.sm) {
                // Tappable info area (expand/collapse for multi-segment, play for single)
                Button {
                    if session.segments.count > 1 {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if expandedSessionIds.contains(session.id) {
                                expandedSessionIds.remove(session.id)
                            } else {
                                expandedSessionIds.insert(session.id)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: HemorySpacing.sm) {
                        // Source icon
                        ZStack {
                            RoundedRectangle(cornerRadius: HemoryRadius.sm)
                                .fill(session.source == .recorded ? Color.hemoryRed.opacity(0.15) : Color.hemoryBlue.opacity(0.15))
                                .frame(width: 44, height: 44)
                            Image(systemName: session.source == .recorded ? "mic.fill" : "square.and.arrow.down.fill")
                                .font(.system(size: 18))
                                .foregroundColor(session.source == .recorded ? .hemoryRed : .hemoryBlue)
                        }
                        
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(session.originalFileName ?? session.sessionId)
                                    .font(HemoryFont.body())
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                
                                // Source badge
                                Text(session.source.rawValue)
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundColor(session.source == .recorded ? .hemoryRed : .hemoryBlue)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(
                                        Capsule().fill(
                                            session.source == .recorded
                                            ? Color.hemoryRed.opacity(0.15)
                                            : Color.hemoryBlue.opacity(0.15)
                                        )
                                    )
                            }
                            
                            HStack(spacing: HemorySpacing.sm) {
                                Text(formatDate(session.startTime))
                                    .font(HemoryFont.small())
                                    .foregroundColor(.hemoryGray500)
                                Text("·").foregroundColor(.hemoryGray600)
                                Text(formatDuration(session.totalDuration))
                                    .font(HemoryFont.small())
                                    .foregroundColor(.hemoryGray500)
                                Text("·").foregroundColor(.hemoryGray600)
                                Text("\(session.segments.count) 段")
                                    .font(HemoryFont.small())
                                    .foregroundColor(.hemoryGray500)
                            }
                        }
                        
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
                
                // Upload status icon
                uploadStatusIcon(for: session)

                // Play / expand button (separate from info area)
                if session.segments.count == 1 {
                    Button {
                        playSegment(session.segments[0])
                    } label: {
                        let isThisPlaying = playingFileName == session.segments[0].fileName && player.isPlaying
                        Image(systemName: isThisPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 24))
                            .foregroundColor(isThisPlaying ? .hemoryYellow : .hemoryBlue)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if expandedSessionIds.contains(session.id) {
                                expandedSessionIds.remove(session.id)
                            } else {
                                expandedSessionIds.insert(session.id)
                            }
                        }
                    } label: {
                        Image(systemName: expandedSessionIds.contains(session.id) ? "chevron.up" : "chevron.down")
                            .font(.system(size: 12))
                            .foregroundColor(.hemoryGray400)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(HemorySpacing.sm)
            
            // Expanded segments
            if expandedSessionIds.contains(session.id) && session.segments.count > 1 {
                VStack(spacing: 0) {
                    Divider().background(Color.hemoryGray700.opacity(0.5))
                    
                    ForEach(session.segments) { segment in
                        segmentRow(segment)
                        if segment.id != session.segments.last?.id {
                            Divider()
                                .background(Color.hemoryGray700.opacity(0.3))
                                .padding(.leading, 52)
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(Color.white.opacity(0.03))
    }
    
    // MARK: - Segment Row
    private func segmentRow(_ segment: UnifiedSegment) -> some View {
        let isThisPlaying = playingFileName == segment.fileName && player.isPlaying
        
        return Button {
            playSegment(segment)
        } label: {
            HStack(spacing: HemorySpacing.sm) {
                // Segment index
                ZStack {
                    Circle()
                        .fill(Color.hemoryGray700.opacity(0.5))
                        .frame(width: 28, height: 28)
                    Text("\(segment.segmentIndex + 1)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(.hemoryGray400)
                }
                .padding(.leading, 8)
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(segment.fileName)
                        .font(.system(size: 12))
                        .foregroundColor(isThisPlaying ? .hemoryBlue : .white.opacity(0.8))
                        .lineLimit(1)
                    
                    HStack(spacing: 6) {
                        if let dur = segment.duration {
                            Text(formatDuration(dur))
                                .font(.system(size: 10))
                                .foregroundColor(.hemoryGray500)
                        }
                        if let size = segment.fileSize {
                            Text(formatFileSize(size))
                                .font(.system(size: 10))
                                .foregroundColor(.hemoryGray500)
                        }
                    }
                }
                
                Spacer()
                
                // Play indicator / button
                Image(systemName: isThisPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 12))
                    .foregroundColor(isThisPlaying ? .hemoryYellow : .hemoryBlue)
                    .frame(width: 28, height: 28)
                    .background(
                        Circle().fill(
                            isThisPlaying
                            ? Color.hemoryYellow.opacity(0.15)
                            : Color.hemoryBlue.opacity(0.1)
                        )
                    )
            }
            .padding(.vertical, 8)
            .padding(.horizontal, HemorySpacing.sm)
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - Playback
    private func playSegment(_ segment: UnifiedSegment) {
        let fileURL = audioDirectory.appendingPathComponent(segment.fileName)
        print("[iPhoneRecordingsView] playSegment tapped: \(segment.fileName)")
        print("[iPhoneRecordingsView] fileURL: \(fileURL.path)")
        print("[iPhoneRecordingsView] fileExists: \(fileManager.fileExists(atPath: fileURL.path))")
        
        guard fileManager.fileExists(atPath: fileURL.path) else {
            print("[iPhoneRecordingsView] ERROR: file not found, aborting play")
            return
        }
        
        if let attrs = try? fileManager.attributesOfItem(atPath: fileURL.path) {
            print("[iPhoneRecordingsView] fileSize: \(attrs[.size] ?? "unknown")")
        }
        
        if playingFileName == segment.fileName && player.isPlaying {
            print("[iPhoneRecordingsView] same file playing, pausing")
            player.pause()
            return
        }
        
        do {
            print("[iPhoneRecordingsView] loading audio...")
            try player.load(url: fileURL)
            print("[iPhoneRecordingsView] loaded, duration=\(player.duration), calling play()")
            player.play()
            playingFileName = segment.fileName
            print("[iPhoneRecordingsView] play() called, isPlaying=\(player.isPlaying)")
        } catch {
            print("[iPhoneRecordingsView] ERROR: play failed: \(error)")
        }
    }
    
    // MARK: - Empty View
    private var emptyView: some View {
        VStack(spacing: HemorySpacing.lg) {
            Spacer()
            ZStack {
                Circle()
                    .fill(Color.hemoryGray800.opacity(0.5))
                    .frame(width: 120, height: 120)
                Image(systemName: "mic.badge.plus")
                    .font(.system(size: 48))
                    .foregroundColor(.hemoryGray500)
            }
            VStack(spacing: HemorySpacing.sm) {
                Text("暂无录音")
                    .font(HemoryFont.headline())
                    .foregroundColor(.white)
                Text("点击首页麦克风按钮开始录音\n或在时间线上点击空白区域导入音频")
                    .font(HemoryFont.body())
                    .foregroundColor(.hemoryGray500)
                    .multilineTextAlignment(.center)
            }
            Spacer()
        }
        .padding(.horizontal, HemorySpacing.xl)
    }
    
    // MARK: - Data Loading
    private func loadSessions() {
        isLoading = true
        Task {
            let loaded = await loadAllSessions()
            await MainActor.run {
                allSessions = loaded.sorted { $0.startTime > $1.startTime }
                displayedCount = pageSize
                isLoading = false
            }
        }
    }
    
    private func loadAllSessions() async -> [UnifiedSession] {
        guard fileManager.fileExists(atPath: audioDirectory.path) else { return [] }
        
        var result: [UnifiedSession] = []
        
        do {
            let contents = try fileManager.contentsOfDirectory(at: audioDirectory, includingPropertiesForKeys: nil)
            let jsonFiles = contents.filter { $0.pathExtension == "json" }
            
            for jsonURL in jsonFiles {
                guard let data = try? Data(contentsOf: jsonURL) else { continue }
                
                // Read source field from JSON to determine type
                guard let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                let sourceField = dict["source"] as? String
                
                // Explicit "recorded", or legacy files without source that decode as iPhoneRecordingSessionMetadata
                let isRecorded = sourceField == "recorded"
                // Explicit "imported", or legacy files with originalFileName/processingStatus
                let isImported = sourceField == "imported" || dict["originalFileName"] != nil || dict["processingStatus"] != nil
                
                if isRecorded {
                    guard let recorded = try? JSONDecoder().decode(iPhoneRecordingSessionMetadata.self, from: data) else { continue }
                    let segments = recorded.segments.map { seg in
                        UnifiedSegment(
                            id: "\(recorded.sessionId)_\(seg.segmentIndex)",
                            segmentIndex: seg.segmentIndex,
                            fileName: seg.fileName,
                            createdAt: seg.createdAt,
                            duration: seg.duration,
                            fileSize: seg.fileSize,
                            status: seg.status.rawValue
                        )
                    }
                    result.append(UnifiedSession(
                        id: recorded.sessionId,
                        sessionId: recorded.sessionId,
                        startTime: recorded.sessionStartTime,
                        source: .recorded,
                        segments: segments,
                        originalFileName: nil
                    ))
                } else if isImported {
                    guard let imported = try? ImportedSessionMetadata.jsonDecoder.decode(ImportedSessionMetadata.self, from: data) else { continue }
                    let segments = imported.segments.map { seg in
                        UnifiedSegment(
                            id: "\(imported.sessionId)_\(seg.segmentIndex)",
                            segmentIndex: seg.segmentIndex,
                            fileName: seg.fileName,
                            createdAt: seg.createdAt,
                            duration: seg.duration,
                            fileSize: seg.fileSize,
                            status: seg.status
                        )
                    }
                    result.append(UnifiedSession(
                        id: imported.sessionId,
                        sessionId: imported.sessionId,
                        startTime: imported.sessionStartTime,
                        source: .imported,
                        segments: segments,
                        originalFileName: imported.originalFileName
                    ))
                } else {
                    // Legacy: no source field, no import markers — try recording decoder
                    if let recorded = try? JSONDecoder().decode(iPhoneRecordingSessionMetadata.self, from: data) {
                        let segments = recorded.segments.map { seg in
                            UnifiedSegment(
                                id: "\(recorded.sessionId)_\(seg.segmentIndex)",
                                segmentIndex: seg.segmentIndex,
                                fileName: seg.fileName,
                                createdAt: seg.createdAt,
                                duration: seg.duration,
                                fileSize: seg.fileSize,
                                status: seg.status.rawValue
                            )
                        }
                        result.append(UnifiedSession(
                            id: recorded.sessionId,
                            sessionId: recorded.sessionId,
                            startTime: recorded.sessionStartTime,
                            source: .recorded,
                            segments: segments,
                            originalFileName: nil
                        ))
                    }
                }
            }
        } catch {
            // ignore
        }
        
        return result
    }
    
    // MARK: - Delete
    private func deleteSession(_ session: UnifiedSession) {
        // Always stop playback before deleting to avoid file lock issues
        if player.isPlaying {
            player.stop()
        }
        playingFileName = nil
        
        for segment in session.segments {
            let fileURL = audioDirectory.appendingPathComponent(segment.fileName)
            try? fileManager.removeItem(at: fileURL)
        }
        let jsonURL = audioDirectory.appendingPathComponent("\(session.sessionId).json")
        try? fileManager.removeItem(at: jsonURL)
        
        allSessions.removeAll { $0.id == session.id }
    }
    
    // MARK: - Upload Status Bar (9.2-9.3)

    private var uploadStatusBar: some View {
        VStack(spacing: 6) {
            if !uploader.isNetworkAvailable {
                // Offline
                HStack(spacing: 8) {
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 14))
                        .foregroundColor(.hemoryGray400)
                    Text("离线，等待网络...")
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray400)
                    Spacer()
                    Text("\(uploader.pendingCount) 待上传")
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray500)
                }
            } else if UserDefaults.standard.bool(forKey: "wifiOnlyUpload") && !uploader.isWiFi && !uploader.allowCellularOnce {
                // Wi-Fi only, on cellular
                HStack(spacing: 8) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 14))
                        .foregroundColor(.hemoryYellow)
                    Text("等待 Wi-Fi...")
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray400)
                    Spacer()
                    Button {
                        uploader.allowCellularOnce = true
                        uploader.forceRetryAll()
                    } label: {
                        Text("使用蜂窝上传")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.hemoryBlue)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.hemoryBlue.opacity(0.15))
                            .clipShape(Capsule())
                    }
                }
            } else {
                // Uploading
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 14))
                        .foregroundColor(.hemoryBlue)
                    if let fileName = uploader.currentUploadFileName {
                        Text(fileName)
                            .font(HemoryFont.small())
                            .foregroundColor(.white.opacity(0.8))
                            .lineLimit(1)
                    }
                    Spacer()
                    let uploaded = uploader.pendingUploads.filter { $0.retryCount >= 10 || uploader.currentUploadFileName == $0.fileName }.count == 0 ? max(0, uploader.pendingUploads.count) : uploader.pendingUploads.count
                    Text("\(uploader.pendingCount) 待上传")
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray500)
                    if uploader.uploadSpeed > 0 {
                        Text("·").foregroundColor(.hemoryGray600)
                        Text(iPhoneVaultUploader.formatSpeed(uploader.uploadSpeed))
                            .font(HemoryFont.small())
                            .foregroundColor(.hemoryGray500)
                    }
                }

                if uploader.uploadProgress > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color.hemoryGray700)
                                .frame(height: 4)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color.hemoryBlue)
                                .frame(width: geo.size.width * uploader.uploadProgress, height: 4)
                        }
                    }
                    .frame(height: 4)
                }
            }
        }
        .padding(HemorySpacing.sm)
        .background(Color.white.opacity(0.05))
        .cornerRadius(HemoryRadius.md)
    }

    // MARK: - Upload Status Icon (9.4-9.6)

    @ViewBuilder
    private func uploadStatusIcon(for session: UnifiedSession) -> some View {
        let status = sessionUploadStatus(session)
        switch status {
        case .uploaded:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14))
                .foregroundColor(.green.opacity(0.7))
        case .uploading:
            Image(systemName: "arrow.up.circle.fill")
                .font(.system(size: 14))
                .foregroundColor(.hemoryBlue)
                .rotationEffect(.degrees(uploader.isUploading ? 360 : 0))
                .animation(.linear(duration: 2).repeatForever(autoreverses: false), value: uploader.isUploading)
        case .pending:
            Image(systemName: "arrow.up.circle")
                .font(.system(size: 14))
                .foregroundColor(.hemoryGray500)
        case .failed:
            Button {
                for seg in session.segments {
                    uploader.retryUpload(fileName: seg.fileName)
                }
            } label: {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundColor(.red)
            }
            .buttonStyle(.plain)
        }
    }

    private func sessionUploadStatus(_ session: UnifiedSession) -> iPhoneVaultUploader.UploadStatusForUI {
        var hasFailed = false
        var hasUploading = false
        var hasPending = false

        for seg in session.segments {
            let s = uploader.uploadStatus(for: seg.fileName)
            switch s {
            case .failed: hasFailed = true
            case .uploading: hasUploading = true
            case .pending: hasPending = true
            case .uploaded: break
            }
        }

        if hasFailed { return .failed }
        if hasUploading { return .uploading }
        if hasPending { return .pending }
        return .uploaded
    }

    // MARK: - Helpers
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy/MM/dd HH:mm"
        return formatter.string(from: date)
    }
    
    private func formatDuration(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
    
    private func formatFileSize(_ bytes: Int64) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.1f KB", Double(bytes) / 1024.0) }
        return String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0))
    }
}
