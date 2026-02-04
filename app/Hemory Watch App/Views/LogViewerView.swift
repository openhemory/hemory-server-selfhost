//
//  LogViewerView.swift
//  Hemory Watch App
//
//  日志查看界面
//  日志自动同步到 iCloud Drive
//

import SwiftUI

struct LogViewerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selectedDate = Date()
    @State private var logContent: String = ""
    @State private var availableDates: [Date] = []
    @State private var showSyncConfirm = false
    
    private let logManager = LogManager.shared
    private let displayDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd"
        return f
    }()
    
    var body: some View {
        ZStack {
            AuraTheme.backgroundGradient
                .ignoresSafeArea()
            
            VStack(spacing: 0) {
                // Header
                headerView
                
                // Date selector
                dateSelectorView
                
                // Log content
                logContentView
            }
        }
        .toolbar(.hidden)
        .onAppear {
            loadAvailableDates()
            loadLogContent()
        }
        .alert("Synced", isPresented: $showSyncConfirm) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Logs synced to iCloud")
        }
    }
    
    // MARK: - Header
    
    private var headerView: some View {
        HStack {
            AuraCornerButton(icon: "chevron.down", color: AuraTheme.lavender) {
                dismiss()
            }
            
            Spacer()
            
            Text("Logs")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white)
            
            Spacer()
            
            // Sync to iCloud button
            Button {
                logManager.forceSync()
                showSyncConfirm = true
            } label: {
                Image(systemName: "icloud.and.arrow.up")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(AuraTheme.softGreen)
                    .frame(width: 32, height: 32)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.top, -30)
        .padding(.bottom, 6)
    }
    
    // MARK: - Date Selector
    
    private var dateSelectorView: some View {
        HStack(spacing: 8) {
            // Previous day button
            Button {
                goToPreviousDay()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(canGoPrevious ? AuraTheme.amber : .gray.opacity(0.3))
            }
            .disabled(!canGoPrevious)
            
            Spacer()
            
            // Current date display
            Text(dateDisplayText)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white.opacity(0.9))
            
            Spacer()
            
            // Next day button
            Button {
                goToNextDay()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(canGoNext ? AuraTheme.amber : .gray.opacity(0.3))
            }
            .disabled(!canGoNext)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.05))
    }
    
    // MARK: - Log Content
    
    private var logContentView: some View {
        ScrollView {
            if logContent.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 24))
                        .foregroundColor(.gray.opacity(0.5))
                    Text("No logs for this date")
                        .font(.system(size: 12))
                        .foregroundColor(.gray.opacity(0.5))
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
            } else {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(logLines, id: \.self) { line in
                        logLineView(line)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }
        }
    }
    
    private func logLineView(_ line: String) -> some View {
        let isError = line.contains("[ERROR]")
        let isWarning = line.contains("[WARN]")
        
        return Text(formatLogLine(line))
            .font(.system(size: 9, design: .monospaced))
            .foregroundColor(isError ? .red.opacity(0.9) : (isWarning ? .orange.opacity(0.9) : .white.opacity(0.7)))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
    }
    
    // MARK: - Helpers
    
    private var logLines: [String] {
        logContent.components(separatedBy: "\n").filter { !$0.isEmpty }
    }
    
    private var dateDisplayText: String {
        if Calendar.current.isDateInToday(selectedDate) {
            return "Today"
        } else if Calendar.current.isDateInYesterday(selectedDate) {
            return "Yesterday"
        } else {
            return displayDateFormatter.string(from: selectedDate)
        }
    }
    
    private var canGoPrevious: Bool {
        guard let oldestDate = availableDates.last else { return false }
        return selectedDate > oldestDate
    }
    
    private var canGoNext: Bool {
        return !Calendar.current.isDateInToday(selectedDate)
    }
    
    private func goToPreviousDay() {
        if let newDate = Calendar.current.date(byAdding: .day, value: -1, to: selectedDate) {
            selectedDate = newDate
            loadLogContent()
        }
    }
    
    private func goToNextDay() {
        if let newDate = Calendar.current.date(byAdding: .day, value: 1, to: selectedDate) {
            selectedDate = newDate
            loadLogContent()
        }
    }
    
    private func loadAvailableDates() {
        availableDates = logManager.getAvailableLogDates()
    }
    
    private func loadLogContent() {
        logContent = logManager.getLogContent(for: selectedDate) ?? ""
    }
    
    private func formatLogLine(_ line: String) -> String {
        // 简化显示：只显示时间和消息
        // 原格式: [2025-01-29 14:30:25.123] [INFO] [Recording] Message
        // 简化为: 14:30:25 [INFO] Message
        
        if let timeRange = line.range(of: #"\d{2}:\d{2}:\d{2}"#, options: .regularExpression) {
            let time = String(line[timeRange])
            
            // 提取级别和消息
            if let levelStart = line.range(of: "] ["),
               let levelEnd = line.range(of: "] [", range: levelStart.upperBound..<line.endIndex) {
                let level = String(line[levelStart.upperBound..<levelEnd.lowerBound])
                
                if let moduleEnd = line.range(of: "] ", range: levelEnd.upperBound..<line.endIndex) {
                    let message = String(line[moduleEnd.upperBound...])
                    return "\(time) [\(level)] \(message)"
                }
            }
        }
        
        return line
    }
}

#Preview {
    LogViewerView()
}
