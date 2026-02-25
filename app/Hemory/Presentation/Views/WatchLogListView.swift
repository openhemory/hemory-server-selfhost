//
//  WatchLogListView.swift
//  Hemory
//
//  Watch 日志列表界面
//

import SwiftUI

struct WatchLogListView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var logFiles: [WatchLogFile] = []
    
    private let fm = FileManager.default
    
    private var watchLogsDirectory: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask).first!
            .appendingPathComponent("watch-logs", isDirectory: true)
    }
    
    struct WatchLogFile: Identifiable {
        let id: String  // 包含文件大小和修改时间，确保文件更新后 SwiftUI 刷新
        let url: URL
        let filename: String
        let date: String
        let fileSize: String
    }
    
    var body: some View {
        ZStack {
            Color.hemoryBackground.ignoresSafeArea()
            
            VStack(spacing: 0) {
                headerView
                
                if logFiles.isEmpty {
                    emptyView
                } else {
                    listView
                }
            }
        }
        .onAppear { loadLogFiles() }
        .onReceive(NotificationCenter.default.publisher(for: .watchLogReceived)) { _ in
            loadLogFiles()
        }
    }
    
    // MARK: - Header
    
    private var headerView: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
            }
            Spacer()
            Text("Watch 日志")
                .font(HemoryFont.headline(18))
                .foregroundColor(.white)
            Spacer()
            Color.clear.frame(width: 40, height: 40)
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.bottom, HemorySpacing.sm)
    }
    
    // MARK: - Empty
    
    private var emptyView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "doc.text")
                .font(.system(size: 40))
                .foregroundColor(.hemoryGray600)
            Text("暂无 Watch 日志")
                .font(HemoryFont.body())
                .foregroundColor(.hemoryGray500)
            Text("请在 Watch 日志界面点击发送")
                .font(HemoryFont.caption())
                .foregroundColor(.hemoryGray600)
            Spacer()
        }
    }
    
    // MARK: - List
    
    private var listView: some View {
        List {
            ForEach(logFiles) { file in
                NavigationLink(destination: WatchLogDetailView(fileURL: file.url, dateLabel: file.date)) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(file.date)
                                .font(HemoryFont.body())
                                .foregroundColor(.white)
                            Text(file.fileSize)
                                .font(HemoryFont.caption())
                                .foregroundColor(.hemoryGray500)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 4)
                }
                .listRowBackground(Color.hemoryCard)
            }
            .onDelete(perform: deleteFiles)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }
    
    // MARK: - Actions
    
    private func loadLogFiles() {
        guard fm.fileExists(atPath: watchLogsDirectory.path) else {
            logFiles = []
            return
        }
        
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyyMMdd"
        let displayFormatter = DateFormatter()
        displayFormatter.dateFormat = "yyyy-MM-dd"
        
        do {
            let files = try fm.contentsOfDirectory(at: watchLogsDirectory, includingPropertiesForKeys: [.fileSizeKey])
                .filter { $0.pathExtension == "log" }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
            
            logFiles = files.map { url in
                let name = url.deletingPathExtension().lastPathComponent
                let dateStr = name.replacingOccurrences(of: "hemory_", with: "")
                let displayDate: String
                if let date = dateFormatter.date(from: dateStr) {
                    displayDate = displayFormatter.string(from: date)
                } else {
                    displayDate = dateStr
                }
                
                let attrs = try? fm.attributesOfItem(atPath: url.path)
                let size = attrs?[.size] as? Int ?? 0
                let modDate = attrs?[.modificationDate] as? Date ?? Date.distantPast
                let sizeStr = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
                
                // id 包含文件大小和修改时间，文件被替换后 id 变化，SwiftUI 强制刷新
                let uniqueId = "\(name)_\(size)_\(Int(modDate.timeIntervalSince1970))"
                
                return WatchLogFile(id: uniqueId, url: url, filename: name, date: displayDate, fileSize: sizeStr)
            }
        } catch {
            logFiles = []
        }
    }
    
    private func deleteFiles(at offsets: IndexSet) {
        for index in offsets {
            let file = logFiles[index]
            try? fm.removeItem(at: file.url)
        }
        logFiles.remove(atOffsets: offsets)
    }
}
