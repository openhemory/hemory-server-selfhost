//
//  LogViewerView.swift
//  Hemory Watch App
//
//  日志文件分享界面（不加载日志内容到内存）
//

import SwiftUI

struct LogViewerView: View {
    enum SendStatus {
        case idle, sending, success, failed
    }
    
    @Environment(\.dismiss) private var dismiss
    @State private var selectedDate = Date()
    @State private var availableDates: [Date] = []
    @State private var sendStatus: SendStatus = .idle
    @State private var fileSize: String = ""
    @State private var hasLogFile = false
    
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
                HStack {
                    AuraCornerButton(icon: "chevron.left", color: AuraTheme.lavender) {
                        dismiss()
                    }
                    
                    Spacer()
                    
                    Text("Diagnostics")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white.opacity(0.9))
                    
                    Spacer()
                    
                    Color.clear.frame(width: 28, height: 28)
                }
                .padding(.horizontal, 12)
                .padding(.top, -30)
                .padding(.bottom, 6)
                
                ScrollView {
                    VStack(spacing: 12) {
                        dateSelectorView
                        fileInfoView
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
            }
        }
        .toolbar(.hidden)
        .onAppear {
            loadAvailableDates()
            updateFileInfo()
        }
    }
    
    // MARK: - Date Selector
    
    private var dateSelectorView: some View {
        HStack(spacing: 8) {
            Button {
                goToPreviousDay()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(canGoPrevious ? AuraTheme.amber : .gray.opacity(0.3))
            }
            .buttonStyle(.plain)
            .disabled(!canGoPrevious)
            
            Spacer()
            
            Text(dateDisplayText)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white.opacity(0.9))
            
            Spacer()
            
            Button {
                goToNextDay()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(canGoNext ? AuraTheme.amber : .gray.opacity(0.3))
            }
            .buttonStyle(.plain)
            .disabled(!canGoNext)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.05))
        .cornerRadius(8)
    }
    
    // MARK: - File Info + Actions
    
    private var fileInfoView: some View {
        VStack(spacing: 12) {
            if hasLogFile {
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 28))
                    .foregroundColor(AuraTheme.lavender.opacity(0.7))
                
                Text(fileSize)
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.5))
                
                // Send button
                Button {
                    sendLogToiPhone()
                } label: {
                    HStack(spacing: 6) {
                        switch sendStatus {
                        case .sending:
                            ProgressView()
                                .tint(.white)
                        case .success:
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                            Text("已发送")
                                .font(.system(size: 11, weight: .medium))
                        case .failed:
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                            Text("发送失败")
                                .font(.system(size: 11, weight: .medium))
                        default:
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 11, weight: .bold))
                            Text("发送到 iPhone")
                                .font(.system(size: 11, weight: .medium))
                        }
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        sendStatus == .success ? Color.green.opacity(0.4) :
                        sendStatus == .failed ? Color.red.opacity(0.4) :
                        AuraTheme.lavender.opacity(0.3)
                    )
                    .cornerRadius(8)
                }
                .buttonStyle(.plain)
                .disabled(sendStatus == .sending || sendStatus == .success)
                
                // Reset log button
                Button {
                    resetLog()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "trash")
                            .font(.system(size: 11, weight: .bold))
                        Text("Reset Log")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(.red.opacity(0.9))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Color.red.opacity(0.15))
                    .cornerRadius(8)
                }
                .buttonStyle(.plain)
            } else {
                Image(systemName: "doc.text")
                    .font(.system(size: 24))
                    .foregroundColor(.gray.opacity(0.5))
                Text("该日期无日志")
                    .font(.system(size: 12))
                    .foregroundColor(.gray.opacity(0.5))
            }
        }
        .padding(.top, 8)
    }
    
    // MARK: - Actions
    
    private func resetLog() {
        logManager.resetLog(for: selectedDate)
        updateFileInfo()
    }
    
    private func sendLogToiPhone() {
        sendStatus = .sending
        
        WatchSessionManager.shared.ensureSessionActive { activated in
            guard activated else {
                LogManager.shared.error(.upload, "LogViewerView: WCSession activation failed")
                self.sendStatus = .failed
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    self.sendStatus = .idle
                }
                return
            }
            
            let result = WatchSessionManager.shared.transferLogFile(for: self.selectedDate)
            switch result {
            case .queued:
                self.sendStatus = .success
            case .failed(let reason):
                LogManager.shared.error(.upload, "LogViewerView: send failed - \(reason)")
                self.sendStatus = .failed
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                self.sendStatus = .idle
            }
        }
    }
    
    // MARK: - Helpers
    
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
            updateFileInfo()
        }
    }
    
    private func goToNextDay() {
        if let newDate = Calendar.current.date(byAdding: .day, value: 1, to: selectedDate) {
            selectedDate = newDate
            updateFileInfo()
        }
    }
    
    private func loadAvailableDates() {
        availableDates = logManager.getAvailableLogDates()
    }
    
    private func updateFileInfo() {
        if let url = logManager.getLogFileURL(for: selectedDate),
           let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? Int64 {
            hasLogFile = true
            fileSize = formatFileSize(size)
        } else {
            hasLogFile = false
            fileSize = ""
        }
    }
    
    private func formatFileSize(_ bytes: Int64) -> String {
        if bytes < 1024 {
            return "\(bytes) B"
        } else if bytes < 1024 * 1024 {
            return String(format: "%.1f KB", Double(bytes) / 1024)
        } else {
            return String(format: "%.1f MB", Double(bytes) / (1024 * 1024))
        }
    }
}

#Preview {
    LogViewerView()
}
