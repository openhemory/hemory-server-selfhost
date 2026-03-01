//
//  iPhoneImportedFilesView.swift
//  Hemory
//
//  iPhone 导入录音/字幕文件列表 — 按时间排序，支持删除和上传 Vault
//

import SwiftUI

struct iPhoneImportedFilesView: View {
    @Binding var isPresented: Bool
    var safeAreaTop: CGFloat = 0
    
    @State private var sessions: [ImportedSessionMetadata] = []
    @State private var isLoading = true
    @State private var sessionToDelete: ImportedSessionMetadata?
    @State private var showDeleteConfirm = false
    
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
                    ProgressView()
                        .tint(.hemoryBlue)
                    Spacer()
                } else if sessions.isEmpty {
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
                Text("iPhone 导入")
                    .font(HemoryFont.headline())
                    .foregroundColor(.white)
                Text("\(sessions.count) 个录音")
                    .font(HemoryFont.small())
                    .foregroundColor(.hemoryGray400)
            }
            Spacer()
            GlassButton(icon: "arrow.clockwise") {
                loadSessions()
            }
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.top, safeAreaTop + HemorySpacing.sm)
        .padding(.bottom, HemorySpacing.sm)
    }
    
    // MARK: - File List
    private var fileListView: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: HemorySpacing.xs) {
                ForEach(sessions, id: \.sessionId) { session in
                    sessionRow(session)
                }
            }
            .padding(.horizontal, HemorySpacing.md)
            .padding(.vertical, HemorySpacing.sm)
            .padding(.bottom, 100)
        }
    }
    
    private func sessionRow(_ session: ImportedSessionMetadata) -> some View {
        HStack(spacing: HemorySpacing.sm) {
            // 图标
            ZStack {
                RoundedRectangle(cornerRadius: HemoryRadius.sm)
                    .fill(Color.hemoryBlue.opacity(0.15))
                    .frame(width: 44, height: 44)
                Image(systemName: "waveform")
                    .font(.system(size: 18))
                    .foregroundColor(.hemoryBlue)
            }
            
            // 信息
            VStack(alignment: .leading, spacing: 4) {
                Text(session.sessionId)
                    .font(HemoryFont.body())
                    .foregroundColor(.white)
                    .lineLimit(1)
                
                HStack(spacing: HemorySpacing.sm) {
                    Text(formatDate(session.sessionStartTime))
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray500)
                    
                    Text("·")
                        .foregroundColor(.hemoryGray600)
                    
                    let totalDuration = session.segments.compactMap(\.duration).reduce(0, +)
                    Text(formatDuration(totalDuration))
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray500)
                    
                    Text("·")
                        .foregroundColor(.hemoryGray600)
                    
                    Text("\(session.segments.count) 段")
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray500)
                }
            }
            
            Spacer()
            
            // 操作按钮
            Menu {
                Button {
                    // TODO: 上传 Vault
                } label: {
                    Label("上传 Vault", systemImage: "icloud.and.arrow.up")
                }
                
                Button(role: .destructive) {
                    sessionToDelete = session
                    showDeleteConfirm = true
                } label: {
                    Label("删除", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16))
                    .foregroundColor(.hemoryGray400)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
        }
        .padding(HemorySpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: HemoryRadius.md)
                .fill(Color.white.opacity(0.03))
        )
    }
    
    // MARK: - Empty View
    private var emptyView: some View {
        VStack(spacing: HemorySpacing.lg) {
            Spacer()
            ZStack {
                Circle()
                    .fill(Color.hemoryGray800.opacity(0.5))
                    .frame(width: 120, height: 120)
                Image(systemName: "iphone.gen3")
                    .font(.system(size: 48))
                    .foregroundColor(.hemoryGray500)
            }
            VStack(spacing: HemorySpacing.sm) {
                Text("暂无导入录音")
                    .font(HemoryFont.headline())
                    .foregroundColor(.white)
                Text("在时间线上点击空白区域可导入音频文件")
                    .font(HemoryFont.body())
                    .foregroundColor(.hemoryGray500)
                    .multilineTextAlignment(.center)
            }
            Spacer()
        }
        .padding(.horizontal, HemorySpacing.xl)
    }
    
    // MARK: - Data
    private func loadSessions() {
        isLoading = true
        Task {
            let loaded = await loadSessionsFromDisk()
            await MainActor.run {
                sessions = loaded.sorted { $0.sessionStartTime > $1.sessionStartTime }
                isLoading = false
            }
        }
    }
    
    private func loadSessionsFromDisk() async -> [ImportedSessionMetadata] {
        guard fileManager.fileExists(atPath: audioDirectory.path) else { return [] }
        
        do {
            let contents = try fileManager.contentsOfDirectory(at: audioDirectory, includingPropertiesForKeys: nil)
            let jsonFiles = contents.filter { $0.pathExtension == "json" }
            
            var result: [ImportedSessionMetadata] = []
            for jsonURL in jsonFiles {
                if let data = try? Data(contentsOf: jsonURL),
                   let meta = try? ImportedSessionMetadata.jsonDecoder.decode(ImportedSessionMetadata.self, from: data) {
                    result.append(meta)
                }
            }
            return result
        } catch {
            return []
        }
    }
    
    private func deleteSession(_ session: ImportedSessionMetadata) {
        // 删除所有音频段文件
        for segment in session.segments {
            let fileURL = audioDirectory.appendingPathComponent(segment.fileName)
            try? fileManager.removeItem(at: fileURL)
        }
        // 删除 JSON 元数据
        let jsonURL = audioDirectory.appendingPathComponent("\(session.sessionId).json")
        try? fileManager.removeItem(at: jsonURL)
        
        // 刷新列表
        sessions.removeAll { $0.sessionId == session.sessionId }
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
}
