//
//  AudioImportView.swift
//  Hemory
//
//  导入录音 Sheet — 时间选择、文件/相册选择、导入处理
//

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation
import CoreMedia

struct AudioImportView: View {
    @Binding var isPresented: Bool
    let initialStartTime: Date
    let initialFileURL: URL?
    var onImportComplete: (() -> Void)?
    
    @State private var startTime: Date
    @State private var endTime: Date
    @State private var selectedFileURL: URL?
    @State private var selectedFileName: String?
    @State private var selectedFileSize: String?
    @State private var isProcessing = false
    @State private var showError = false
    @State private var errorMessage = ""
    @State private var showFilePicker = false
    @State private var showPhotoPicker = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @ObservedObject private var debugMode = DebugModeManager.shared
    @State private var progressMessage = ""
    @State private var progressDetail = ""
    @State private var progressValue: Double = 0
    @State private var debugLogs: [String] = []
    @State private var importCompleted = false
    @State private var completionSummary = ""
    @State private var isLoadingPhoto = false
    @State private var fileNameParsedDate: Date?
    @State private var fileDuration: Double?
    
    init(isPresented: Binding<Bool>, initialStartTime: Date, initialFileURL: URL? = nil, onImportComplete: (() -> Void)? = nil) {
        self._isPresented = isPresented
        self.initialStartTime = initialStartTime
        self.initialFileURL = initialFileURL
        self.onImportComplete = onImportComplete
        self._startTime = State(initialValue: initialStartTime)
        self._endTime = State(initialValue: initialStartTime.addingTimeInterval(3600))
    }
    
    var body: some View {
        NavigationView {
            Form {
                Section("时间范围") {
                    DatePicker("开始时间", selection: $startTime, displayedComponents: [.date, .hourAndMinute])
                    DatePicker("结束时间", selection: $endTime, displayedComponents: [.date, .hourAndMinute])
                    if let parsed = fileNameParsedDate {
                        Button {
                            startTime = parsed
                            endTime = parsed.addingTimeInterval(fileDuration ?? 3600)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.system(size: 12))
                                Text("使用文件名时间: \(Self.formatDateCompact(parsed))")
                                    .font(.system(size: 13))
                            }
                            .foregroundColor(.hemoryBlue)
                        }
                    }
                }
                .onChange(of: startTime) { _, newValue in
                    if let dur = fileDuration {
                        endTime = newValue.addingTimeInterval(dur)
                    } else if endTime <= newValue {
                        endTime = newValue.addingTimeInterval(3600)
                    }
                }
                
                Section("选择文件") {
                    Button {
                        showFilePicker = true
                    } label: {
                        Label("选择文件", systemImage: "doc")
                    }
                    .disabled(isLoadingPhoto)
                    
                    Button {
                        showPhotoPicker = true
                    } label: {
                        Label("从相册导入", systemImage: "photo.on.rectangle")
                    }
                    .disabled(isLoadingPhoto)
                    
                    if isLoadingPhoto {
                        HStack {
                            ProgressView()
                                .controlSize(.small)
                            Text("正在准备视频...")
                                .font(.system(size: 14))
                                .foregroundColor(.secondary)
                        }
                    }
                    
                    if let name = selectedFileName {
                        HStack {
                            Image(systemName: "waveform")
                                .foregroundColor(.hemoryBlue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name)
                                    .font(.system(size: 14))
                                    .lineLimit(1)
                                if isLoadingPhoto {
                                    Text("加载中...")
                                        .font(.system(size: 12))
                                        .foregroundColor(.secondary)
                                } else {
                                    HStack(spacing: 6) {
                                        if let size = selectedFileSize {
                                            Text(size)
                                                .font(.system(size: 12))
                                                .foregroundColor(.secondary)
                                        }
                                        if let dur = fileDuration {
                                            Text("·")
                                                .font(.system(size: 12))
                                                .foregroundColor(.secondary)
                                            Text(Self.formatDuration(dur))
                                                .font(.system(size: 12))
                                                .foregroundColor(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                
                if !isProcessing {
                    Section {
                        Button {
                            Task { await performImport() }
                        } label: {
                            Text("开始导入")
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(selectedFileURL == nil || isLoadingPhoto)
                    }
                }
                
                if isProcessing {
                    Section("导入进度") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .foregroundColor(.hemoryBlue)
                                Text(progressMessage.isEmpty ? "准备中..." : progressMessage)
                                    .font(.system(size: 15, weight: .medium))
                                Spacer()
                            }
                            
                            ProgressView(value: progressValue, total: 1.0)
                                .tint(.hemoryBlue)
                            
                            if !progressDetail.isEmpty {
                                Text(progressDetail)
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                
                if importCompleted {
                    Section("导入完成") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.green)
                                Text("导入成功")
                                    .font(.system(size: 15, weight: .medium))
                            }
                            Text(completionSummary)
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 4)
                        
                        Button {
                            onImportComplete?()
                            isPresented = false
                        } label: {
                            Text("确认")
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                
                if debugMode.isEnabled && !debugLogs.isEmpty {
                    Section("Debug 日志") {
                        ScrollViewReader { proxy in
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 2) {
                                    ForEach(Array(debugLogs.enumerated()), id: \.offset) { index, log in
                                        Text(log)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(.hemoryGray400)
                                            .id(index)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(height: 200)
                            .onChange(of: debugLogs.count) { _, _ in
                                withAnimation {
                                    proxy.scrollTo(debugLogs.count - 1, anchor: .bottom)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("导入录音")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { isPresented = false }
                        .disabled(isProcessing)
                }
            }
            .disabled(isProcessing)
        }
        .preferredColorScheme(.dark)
        .fileImporter(
            isPresented: $showFilePicker,
            allowedContentTypes: Self.audioContentTypes,
            allowsMultipleSelection: false
        ) { result in
            handleFilePickerResult(result)
        }
        .photosPicker(
            isPresented: $showPhotoPicker,
            selection: $selectedPhotoItem,
            matching: .videos
        )
        .onChange(of: selectedPhotoItem) { _, newItem in
            Task { await handlePhotoPickerResult(newItem) }
        }
        .alert("导入失败", isPresented: $showError) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(errorMessage)
        }
        .onAppear {
            if let url = initialFileURL {
                prepopulateFile(url)
            }
        }
        .onDisappear {
            releaseCurrentFile()
        }
    }
    
    // MARK: - Prepopulate from shared file
    
    private func releaseCurrentFile() {
        selectedFileURL?.stopAccessingSecurityScopedResource()
    }
    
    private func prepopulateFile(_ url: URL) {
        releaseCurrentFile()
        let _ = url.startAccessingSecurityScopedResource()
        
        guard FileManager.default.fileExists(atPath: url.path) else {
            print("[AudioImportView] 预填充文件不存在: \(url.lastPathComponent)")
            errorMessage = "无法访问共享文件，请重新选择"
            showError = true
            return
        }
        
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = attrs?[.size] as? Int64 ?? 0
        
        selectedFileURL = url
        selectedFileName = url.lastPathComponent
        selectedFileSize = formatFileSize(fileSize)
        fileNameParsedDate = FileNameDateParser.parse(url.lastPathComponent)
        updateEndTimeFromFile(url)
    }
    
    // MARK: - Supported Types
    
    static let audioContentTypes: [UTType] = [
        .audio, .mpeg4Audio, .mp3, .wav, .aiff,
        .mpeg4Movie, .movie, .video
    ]
    
    // MARK: - File Picker
    
    private func handleFilePickerResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            releaseCurrentFile()
            let accessGranted = url.startAccessingSecurityScopedResource()
            print("[AudioImportView] 文件选择: \(url.lastPathComponent), securityAccess=\(accessGranted)")
            if !accessGranted {
                print("[AudioImportView] 无法获取文件访问权限")
                errorMessage = "无法访问所选文件，请重试"
                showError = true
                return
            }
            print("[AudioImportView] 文件路径: \(url.path), 存在: \(FileManager.default.fileExists(atPath: url.path))")
            
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let fileSize = attrs?[.size] as? Int64 ?? 0
            
            selectedFileURL = url
            selectedFileName = url.lastPathComponent
            selectedFileSize = formatFileSize(fileSize)
            fileNameParsedDate = FileNameDateParser.parse(url.lastPathComponent)
            updateEndTimeFromFile(url)
        case .failure(let error):
            print("[AudioImportView] 文件选择失败: \(error.localizedDescription)")
        }
    }
    
    // MARK: - Photo Picker
    
    private func handlePhotoPickerResult(_ item: PhotosPickerItem?) async {
        guard let item = item else { return }
        
        await MainActor.run {
            isLoadingPhoto = true
            selectedFileName = "相册视频"
            selectedFileSize = nil
            selectedFileURL = nil
        }
        
        do {
            var movie: VideoTransferable?
            movie = try await item.loadTransferable(type: VideoTransferable.self)
            if movie == nil {
                movie = try await item.loadTransferable(type: MPEG4VideoTransferable.self)
                    .map { VideoTransferable(url: $0.url) }
            }
            
            guard let movie = movie else {
                await MainActor.run {
                    isLoadingPhoto = false
                    selectedFileName = nil
                    errorMessage = "无法加载所选视频，格式可能不支持"
                    showError = true
                }
                return
            }
            let attrs = try? FileManager.default.attributesOfItem(atPath: movie.url.path)
            let fileSize = attrs?[.size] as? Int64 ?? 0
            
            await MainActor.run {
                releaseCurrentFile()
                selectedFileURL = movie.url
                selectedFileName = movie.url.lastPathComponent
                selectedFileSize = formatFileSize(fileSize)
                isLoadingPhoto = false
            }
            updateEndTimeFromFile(movie.url)
        } catch {
            await MainActor.run {
                isLoadingPhoto = false
                selectedFileName = nil
                errorMessage = "无法加载视频: \(error.localizedDescription)"
                showError = true
            }
        }
    }
    
    // MARK: - Import
    
    private func performImport() async {
        guard let fileURL = selectedFileURL else { return }
        
        isProcessing = true
        progressMessage = "准备中..."
        progressDetail = ""
        progressValue = 0
        debugLogs = []
        
        let stream = await AudioImportProcessor.shared.processAudioImportWithProgress(
            sourceURL: fileURL,
            startTime: startTime
        )
        
        var importFailed = false
        
        for await event in stream {
            await MainActor.run {
                switch event {
                case .preparing(let totalDuration, let estimatedSegments):
                    progressMessage = "准备中..."
                    progressDetail = "时长 \(Self.formatDuration(totalDuration)), 预计 \(estimatedSegments) 段"
                    progressValue = 0
                case .transcoding(let completed, let total, let segProgress):
                    let segFraction = total > 0 ? (Double(completed) + segProgress) / Double(total) : 0
                    progressValue = min(max(segFraction * 0.9, 0), 1.0)
                    progressMessage = "正在转码..."
                    if total > 1 {
                        progressDetail = "\(completed)/\(total) 段 (\(Int(progressValue * 100))%)"
                    } else {
                        progressDetail = "\(Int(progressValue * 100))%"
                    }
                case .generatingMetadata:
                    progressMessage = "正在生成元数据..."
                    progressDetail = ""
                    progressValue = 0.95
                case .log(let text):
                    debugLogs.append(text)
                    if text.contains("元数据已写入") {
                        completionSummary = text
                    }
                case .completed:
                    progressMessage = "完成"
                    progressValue = 1.0
                case .failed(let error):
                    errorMessage = error.localizedDescription
                    importFailed = true
                }
            }
        }
        
        fileURL.stopAccessingSecurityScopedResource()
        selectedFileURL = nil
        isProcessing = false
        
        if importFailed {
            showError = true
        } else {
            importCompleted = true
        }
    }
    
    // MARK: - Duration Detection
    
    private func updateEndTimeFromFile(_ url: URL) {
        Task {
            do {
                let asset = AVFoundation.AVURLAsset(url: url)
                let duration = try await asset.load(.duration)
                let seconds = CMTimeGetSeconds(duration)
                guard seconds > 0, seconds.isFinite else { return }
                await MainActor.run {
                    fileDuration = seconds
                    endTime = startTime.addingTimeInterval(seconds)
                }
            } catch {
                print("[AudioImportView] 获取时长失败: \(error.localizedDescription)")
            }
        }
    }
    
    // MARK: - Helpers
    
    static func formatDuration(_ seconds: Double) -> String {
        let mins = Int(seconds) / 60
        let secs = Int(seconds) % 60
        if mins >= 60 {
            let hours = mins / 60
            let remainMins = mins % 60
            return "\(hours)h\(remainMins)m"
        }
        return "\(mins)m\(secs)s"
    }
    
    static func formatDateCompact(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        formatter.timeZone = .current
        return formatter.string(from: date)
    }
    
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

// MARK: - Video Transferable

struct VideoTransferable: Transferable {
    let url: URL
    
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let tempDir = FileManager.default.temporaryDirectory
            let destURL = tempDir.appendingPathComponent(received.file.lastPathComponent)
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.copyItem(at: received.file, to: destURL)
            return Self(url: destURL)
        }
    }
}

struct MPEG4VideoTransferable: Transferable {
    let url: URL
    
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .mpeg4Movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let tempDir = FileManager.default.temporaryDirectory
            let destURL = tempDir.appendingPathComponent(received.file.lastPathComponent)
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.copyItem(at: received.file, to: destURL)
            return Self(url: destURL)
        }
    }
}
