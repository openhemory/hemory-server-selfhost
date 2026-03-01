//
//  iPhoneLogListView.swift
//  Hemory
//
//  iPhone 日志列表界面
//

import SwiftUI

struct iPhoneLogListView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var logFiles: [iPhoneLogFile] = []
    
    private let fm = FileManager.default
    
    struct iPhoneLogFile: Identifiable {
        let id: String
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
            Text("iPhone 日志")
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
            Text("暂无 iPhone 日志")
                .font(HemoryFont.body())
                .foregroundColor(.hemoryGray500)
            Text("录音和后台操作日志将自动记录")
                .font(HemoryFont.caption())
                .foregroundColor(.hemoryGray600)
            Spacer()
        }
    }
    
    // MARK: - List
    
    private var listView: some View {
        List {
            ForEach(logFiles) { file in
                NavigationLink(destination: iPhoneLogDetailView(fileURL: file.url, dateLabel: file.date)) {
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
        let files = iPhoneLogger.shared.logFileURLs()
        
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyyMMdd"
        let displayFormatter = DateFormatter()
        displayFormatter.dateFormat = "yyyy-MM-dd"
        
        logFiles = files.map { url in
            let name = url.deletingPathExtension().lastPathComponent
            let displayDate: String
            if let date = dateFormatter.date(from: name) {
                displayDate = displayFormatter.string(from: date)
            } else {
                displayDate = name
            }
            
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            let size = attrs?[.size] as? Int ?? 0
            let modDate = attrs?[.modificationDate] as? Date ?? Date.distantPast
            let sizeStr = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
            
            let uniqueId = "\(name)_\(size)_\(Int(modDate.timeIntervalSince1970))"
            
            return iPhoneLogFile(id: uniqueId, url: url, filename: name, date: displayDate, fileSize: sizeStr)
        }
    }
    
    private func deleteFiles(at offsets: IndexSet) {
        for index in offsets {
            iPhoneLogger.shared.deleteLog(at: logFiles[index].url)
        }
        logFiles.remove(atOffsets: offsets)
    }
}

// MARK: - Detail View

struct iPhoneLogDetailView: View {
    let fileURL: URL
    let dateLabel: String
    
    @State private var logContent: String = ""
    
    var body: some View {
        ZStack {
            Color.hemoryBackground.ignoresSafeArea()
            
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    ShareLink(item: fileURL) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 18))
                            .foregroundColor(.hemoryBlue)
                            .frame(width: 40, height: 40)
                    }
                }
                .padding(.horizontal, HemorySpacing.md)
                
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(logLines, id: \.self) { line in
                            logLineView(line)
                        }
                    }
                    .padding(.horizontal, HemorySpacing.sm)
                    .padding(.vertical, HemorySpacing.sm)
                }
            }
        }
        .navigationTitle(dateLabel)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { loadContent() }
    }
    
    private var logLines: [String] {
        logContent.components(separatedBy: "\n").filter { !$0.isEmpty }
    }
    
    private func logLineView(_ line: String) -> some View {
        let isError = line.contains("[ERROR]")
        let isWarning = line.contains("[WARN]")
        let color: Color = isError ? .hemoryRed : (isWarning ? .orange : .hemoryGray400)
        
        return Text(line)
            .font(.system(size: 11, design: .monospaced))
            .foregroundColor(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 1)
    }
    
    private func loadContent() {
        logContent = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? "无法读取日志文件"
    }
}
