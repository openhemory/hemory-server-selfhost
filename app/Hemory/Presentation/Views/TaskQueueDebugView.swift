//
//  TaskQueueDebugView.swift
//  Hemory
//
//  任务队列调试窗口 - 显示任务进度和工作日志
//

import SwiftUI

struct TaskQueueDebugView: View {
    @Binding var isPresented: Bool
    @State private var tasks: [AnyQueueableTask] = []
    @State private var logs: [TaskLogEntry] = []
    @State private var selectedTab: DebugTab = .tasks
    @State private var isExpanded = true
    @ObservedObject private var bluetoothLogManager = BluetoothLogManager.shared
    
    enum DebugTab {
        case tasks, logs, bluetooth
    }
    
    var body: some View {
        VStack(spacing: 0) {
            // Header
            headerView
            
            if isExpanded {
                // Tab Selector
                tabSelector
                
                // Content
                contentView
            }
        }
        .background(Color.hemoryCard.opacity(0.95))
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: HemoryRadius.lg))
        .overlay(
            RoundedRectangle(cornerRadius: HemoryRadius.lg)
                .stroke(Color.hemoryCardBorder, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.3), radius: 20, y: -5)
        .padding(.horizontal, HemorySpacing.md)
        .padding(.bottom, HemorySpacing.sm)
        .onAppear { startMonitoring() }
    }
    
    // MARK: - Header
    private var headerView: some View {
        HStack {
            Button {
                withAnimation(.spring(response: 0.3)) {
                    isExpanded.toggle()
                }
            } label: {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.up")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.hemoryGray400)
            }
            
            Image(systemName: "ant.fill")
                .font(.system(size: 14))
                .foregroundColor(.hemoryPurple)
            
            Text("Debug")
                .font(HemoryFont.caption())
                .foregroundColor(.hemoryGray300)
            
            // Status indicator
            if !tasks.filter({ $0.status == .running }).isEmpty {
                Circle()
                    .fill(Color.hemoryGreen)
                    .frame(width: 6, height: 6)
                Text("Running")
                    .font(HemoryFont.small())
                    .foregroundColor(.hemoryGreen)
            }
            
            Spacer()
            
            // Task count badge
            if !tasks.isEmpty {
                Text("\(tasks.count)")
                    .font(HemoryFont.small())
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.hemoryPurple)
                    .clipShape(Capsule())
            }
            
            Button {
                withAnimation(.spring(response: 0.3)) {
                    isPresented = false
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.hemoryGray400)
                    .padding(6)
                    .background(Color.white.opacity(0.1))
                    .clipShape(Circle())
            }
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.vertical, HemorySpacing.sm)
    }
    
    // MARK: - Tab Selector
    private var tabSelector: some View {
        HStack(spacing: HemorySpacing.xs) {
            tabButton(title: "Tasks", tab: .tasks, count: tasks.count)
            tabButton(title: "Logs", tab: .logs, count: logs.count)
            tabButton(title: "BLE", tab: .bluetooth, count: bluetoothLogManager.logs.count)
            Spacer()
            
            // Clear logs button
            if selectedTab == .logs && !logs.isEmpty {
                Button {
                    withAnimation { logs.removeAll() }
                } label: {
                    Text("Clear")
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray400)
                }
            }
            
            // Clear bluetooth logs button
            if selectedTab == .bluetooth && !bluetoothLogManager.logs.isEmpty {
                Button {
                    withAnimation { bluetoothLogManager.clearLogs() }
                } label: {
                    Text("Clear")
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray400)
                }
            }
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.bottom, HemorySpacing.sm)
    }
    
    private func tabButton(title: String, tab: DebugTab, count: Int) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                selectedTab = tab
            }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(HemoryFont.caption())
                if count > 0 {
                    Text("\(count)")
                        .font(HemoryFont.small())
                        .padding(.horizontal, 4)
                        .background(selectedTab == tab ? Color.hemoryPurple : Color.hemoryGray600)
                        .clipShape(Capsule())
                }
            }
            .foregroundColor(selectedTab == tab ? .white : .hemoryGray400)
            .padding(.horizontal, HemorySpacing.sm)
            .padding(.vertical, HemorySpacing.xs)
            .background(selectedTab == tab ? Color.white.opacity(0.1) : Color.clear)
            .clipShape(Capsule())
        }
    }
    
    // MARK: - Content
    private var contentView: some View {
        ScrollView {
            LazyVStack(spacing: HemorySpacing.xs) {
                switch selectedTab {
                case .tasks:
                    if tasks.isEmpty {
                        emptyStateView(icon: "checkmark.circle", text: "No tasks in queue")
                    } else {
                        ForEach(tasks, id: \.id) { task in
                            taskRow(task)
                        }
                    }
                case .logs:
                    if logs.isEmpty {
                        emptyStateView(icon: "doc.text", text: "No logs yet")
                    } else {
                        ForEach(logs) { log in
                            logRow(log)
                        }
                    }
                case .bluetooth:
                    if bluetoothLogManager.logs.isEmpty {
                        emptyStateView(icon: "antenna.radiowaves.left.and.right", text: "No Bluetooth logs")
                    } else {
                        ForEach(bluetoothLogManager.logs) { log in
                            bluetoothLogRow(log)
                        }
                    }
                }
            }
            .padding(.horizontal, HemorySpacing.md)
            .padding(.bottom, HemorySpacing.sm)
        }
        .frame(height: 180)
    }
    
    private func emptyStateView(icon: String, text: String) -> some View {
        VStack(spacing: HemorySpacing.sm) {
            Image(systemName: icon)
                .font(.system(size: 24))
                .foregroundColor(.hemoryGray500)
            Text(text)
                .font(HemoryFont.caption())
                .foregroundColor(.hemoryGray500)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, HemorySpacing.xl)
    }
    
    // MARK: - Task Row
    private func taskRow(_ task: AnyQueueableTask) -> some View {
        VStack(alignment: .leading, spacing: HemorySpacing.xs) {
            HStack {
                // Task type icon
                Image(systemName: taskIcon(for: task.type))
                    .font(.system(size: 12))
                    .foregroundColor(taskColor(for: task.status))
                
                // Task type
                Text(taskTypeName(task.type))
                    .font(HemoryFont.caption())
                    .foregroundColor(.white)
                
                Spacer()
                
                // Status badge
                Text(task.status.rawValue)
                    .font(HemoryFont.small())
                    .foregroundColor(taskColor(for: task.status))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(taskColor(for: task.status).opacity(0.2))
                    .clipShape(Capsule())
            }
            
            // Progress bar (if running)
            if task.status == .running {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(Color.hemoryGray700)
                        Rectangle()
                            .fill(LinearGradient.hemoryPrimaryGradient)
                            .frame(width: geo.size.width * task.progress)
                    }
                }
                .frame(height: 3)
                .clipShape(Capsule())
                
                Text("\(Int(task.progress * 100))%")
                    .font(HemoryFont.small())
                    .foregroundColor(.hemoryGray400)
            }
            
            // Error message
            if let error = task.errorMessage {
                Text(error)
                    .font(HemoryFont.small())
                    .foregroundColor(.hemoryRed)
                    .lineLimit(1)
            }
        }
        .padding(HemorySpacing.sm)
        .background(Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: HemoryRadius.sm))
    }
    
    // MARK: - Log Row
    private func logRow(_ log: TaskLogEntry) -> some View {
        HStack(alignment: .top, spacing: HemorySpacing.sm) {
            // Time
            Text(log.timeString)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundColor(.hemoryGray500)
            
            // Level indicator
            Circle()
                .fill(logLevelColor(log.level))
                .frame(width: 6, height: 6)
                .padding(.top, 4)
            
            // Message
            Text(log.message)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.hemoryGray300)
                .lineLimit(2)
            
            Spacer()
        }
        .padding(.vertical, 4)
    }
    
    // MARK: - Bluetooth Log Row
    private func bluetoothLogRow(_ log: BluetoothLogEntry) -> some View {
        HStack(alignment: .top, spacing: HemorySpacing.sm) {
            // Time
            Text(log.timeString)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundColor(.hemoryGray500)
            
            // Level indicator
            Circle()
                .fill(bluetoothLogLevelColor(log.level))
                .frame(width: 6, height: 6)
                .padding(.top, 4)
            
            // Message
            Text(log.message)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.hemoryGray300)
                .lineLimit(2)
            
            Spacer()
        }
        .padding(.vertical, 4)
    }
    
    private func bluetoothLogLevelColor(_ level: BluetoothLogLevel) -> Color {
        switch level {
        case .debug: return .hemoryGray500
        case .info: return .hemoryBlue
        case .warning: return .hemoryYellow
        case .error: return .hemoryRed
        }
    }
    
    // MARK: - Helpers
    private func taskIcon(for type: TaskType) -> String {
        switch type {
        case .audioTransfer: return "arrow.left.arrow.right"
        case .audioConversion: return "waveform"
        case .audioSegmentation: return "scissors"
        case .speechRecognition: return "text.bubble"
        case .cloudUpload: return "arrow.up.circle"
        case .cloudDownload: return "arrow.down.circle"
        case .llmRequest: return "sparkles"
        case .recordingCardConnect: return "antenna.radiowaves.left.and.right"
        case .recordingCardFileList: return "list.bullet"
        case .recordingCardSync: return "arrow.triangle.2.circlepath"
        case .watchFileSync: return "applewatch"
        }
    }
    
    private func taskTypeName(_ type: TaskType) -> String {
        switch type {
        case .audioTransfer: return "Audio Transfer"
        case .audioConversion: return "Audio Conversion"
        case .audioSegmentation: return "Audio Segmentation"
        case .speechRecognition: return "Speech Recognition"
        case .cloudUpload: return "Cloud Upload"
        case .cloudDownload: return "Cloud Download"
        case .llmRequest: return "LLM Request"
        case .recordingCardConnect: return "录音卡连接"
        case .recordingCardFileList: return "录音卡文件列表"
        case .recordingCardSync: return "录音卡同步"
        case .watchFileSync: return "Watch 文件同步"
        }
    }
    
    private func taskColor(for status: TaskStatus) -> Color {
        switch status {
        case .pending: return .hemoryGray400
        case .running: return .hemoryBlue
        case .completed: return .hemoryGreen
        case .failed: return .hemoryRed
        case .cancelled: return .hemoryYellow
        }
    }
    
    private func logLevelColor(_ level: TaskLogLevel) -> Color {
        switch level {
        case .debug: return .hemoryGray500
        case .info: return .hemoryBlue
        case .warning: return .hemoryYellow
        case .error: return .hemoryRed
        }
    }
    
    // MARK: - Monitoring
    private func startMonitoring() {
        Task {
            // Initial load
            tasks = await TaskQueueService.shared.getAllTasks()
            
            // Listen for events
            for await event in await TaskQueueService.shared.events {
                await MainActor.run {
                    handleEvent(event)
                }
            }
        }
    }
    
    private func handleEvent(_ event: TaskQueueEvent) {
        Task {
            tasks = await TaskQueueService.shared.getAllTasks()
        }
        
        let timestamp = Date()
        switch event {
        case .taskAdded(let id):
            addLog(.info, "Task added: \(id.uuidString.prefix(8))")
        case .taskStarted(let id):
            addLog(.info, "Task started: \(id.uuidString.prefix(8))")
        case .taskProgress(let id, let progress):
            if Int(progress * 100) % 25 == 0 {
                addLog(.debug, "Progress \(id.uuidString.prefix(8)): \(Int(progress * 100))%")
            }
        case .taskCompleted(let id):
            addLog(.info, "Task completed: \(id.uuidString.prefix(8))")
        case .taskFailed(let id, let error):
            addLog(.error, "Task failed: \(id.uuidString.prefix(8)) - \(error)")
        case .queueEmpty:
            addLog(.info, "Queue empty")
        }
    }
    
    private func addLog(_ level: TaskLogLevel, _ message: String) {
        let entry = TaskLogEntry(level: level, message: message, timestamp: Date())
        withAnimation {
            logs.insert(entry, at: 0)
            if logs.count > 100 { logs.removeLast() }
        }
    }
}

// MARK: - Log Models

enum TaskLogLevel {
    case debug, info, warning, error
}

struct TaskLogEntry: Identifiable {
    let id = UUID()
    let level: TaskLogLevel
    let message: String
    let timestamp: Date
    
    var timeString: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: timestamp)
    }
}

#Preview {
    ZStack {
        Color.hemoryBackground.ignoresSafeArea()
        VStack {
            Spacer()
            TaskQueueDebugView(isPresented: .constant(true))
        }
    }
}
