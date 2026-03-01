//
//  SubtitleImportView.swift
//  Hemory
//
//  导入对话字幕 Sheet — 时间选择、文件选择、导入存储
//

import SwiftUI
import UniformTypeIdentifiers

struct SubtitleImportView: View {
    @Binding var isPresented: Bool
    let initialStartTime: Date
    let initialFileURL: URL?
    
    @State private var startTime: Date
    @State private var endTime: Date
    @State private var selectedFileURL: URL?
    @State private var selectedFileName: String?
    @State private var selectedFileSize: String?
    @State private var isProcessing = false
    @State private var showError = false
    @State private var errorMessage = ""
    @State private var showFilePicker = false
    
    init(isPresented: Binding<Bool>, initialStartTime: Date, initialFileURL: URL? = nil) {
        self._isPresented = isPresented
        self.initialStartTime = initialStartTime
        self.initialFileURL = initialFileURL
        self._startTime = State(initialValue: initialStartTime)
        self._endTime = State(initialValue: initialStartTime.addingTimeInterval(3600))
    }
    
    var body: some View {
        NavigationView {
            Form {
                Section("时间范围") {
                    DatePicker("开始时间", selection: $startTime, displayedComponents: [.date, .hourAndMinute])
                    DatePicker("结束时间", selection: $endTime, displayedComponents: [.date, .hourAndMinute])
                }
                .onChange(of: startTime) { _, newValue in
                    if endTime <= newValue {
                        endTime = newValue.addingTimeInterval(3600)
                    }
                }
                
                Section("选择文件") {
                    Button {
                        showFilePicker = true
                    } label: {
                        Label("选择文件", systemImage: "doc.text")
                    }
                    
                    if let name = selectedFileName {
                        HStack {
                            Image(systemName: "captions.bubble")
                                .foregroundColor(.hemoryBlue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name)
                                    .font(.system(size: 14))
                                    .lineLimit(1)
                                if let size = selectedFileSize {
                                    Text(size)
                                        .font(.system(size: 12))
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                }
                
                Section {
                    Button {
                        performImport()
                    } label: {
                        Text("导入")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(selectedFileURL == nil || isProcessing)
                }
            }
            .navigationTitle("导入对话字幕")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { isPresented = false }
                }
            }
        }
        .preferredColorScheme(.dark)
        .fileImporter(
            isPresented: $showFilePicker,
            allowedContentTypes: [.plainText, .text, UTType(filenameExtension: "srt") ?? .plainText],
            allowsMultipleSelection: false
        ) { result in
            handleFilePickerResult(result)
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
        guard url.startAccessingSecurityScopedResource() else {
            print("[SubtitleImportView] 预填充文件无法获取访问权限: \(url.lastPathComponent)")
            errorMessage = "无法访问共享文件，请重新选择"
            showError = true
            return
        }
        
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = attrs?[.size] as? Int64 ?? 0
        
        selectedFileURL = url
        selectedFileName = url.lastPathComponent
        selectedFileSize = formatFileSize(fileSize)
        
        if let parsed = FileNameDateParser.parse(url.lastPathComponent) {
            startTime = parsed
            endTime = parsed.addingTimeInterval(3600)
        }
    }
    
    // MARK: - File Picker
    
    private func handleFilePickerResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            releaseCurrentFile()
            guard url.startAccessingSecurityScopedResource() else { return }
            
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let fileSize = attrs?[.size] as? Int64 ?? 0
            
            selectedFileURL = url
            selectedFileName = url.lastPathComponent
            selectedFileSize = formatFileSize(fileSize)
            
            if let parsed = FileNameDateParser.parse(url.lastPathComponent) {
                startTime = parsed
                endTime = parsed.addingTimeInterval(3600)
            }
        case .failure:
            break
        }
    }
    
    // MARK: - Import
    
    private func performImport() {
        guard let fileURL = selectedFileURL else { return }
        
        do {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            let subtitlesDir = docs.appendingPathComponent("subtitles", isDirectory: true)
            
            if !FileManager.default.fileExists(atPath: subtitlesDir.path) {
                try FileManager.default.createDirectory(at: subtitlesDir, withIntermediateDirectories: true)
            }
            
            let destURL = subtitlesDir.appendingPathComponent(fileURL.lastPathComponent)
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.copyItem(at: fileURL, to: destURL)
            
            fileURL.stopAccessingSecurityScopedResource()
            selectedFileURL = nil
            isPresented = false
        } catch {
            fileURL.stopAccessingSecurityScopedResource()
            selectedFileURL = nil
            errorMessage = "文件复制失败: \(error.localizedDescription)"
            showError = true
        }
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
