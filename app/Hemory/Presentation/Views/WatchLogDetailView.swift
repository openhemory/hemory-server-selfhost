//
//  WatchLogDetailView.swift
//  Hemory
//
//  Watch 日志详情界面
//

import SwiftUI

struct WatchLogDetailView: View {
    let fileURL: URL
    let dateLabel: String
    
    @State private var logContent: String = ""
    
    var body: some View {
        ZStack {
            Color.hemoryBackground.ignoresSafeArea()
            
            VStack(spacing: 0) {
                // Toolbar with share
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
                
                // Log content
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
        .onReceive(NotificationCenter.default.publisher(for: .watchLogReceived)) { _ in
            loadContent()
        }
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
