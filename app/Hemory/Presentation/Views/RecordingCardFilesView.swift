//
//  RecordingCardFilesView.swift
//  Hemory
//
//  录音卡文件列表视图 - 显示和同步录音卡中的音频文件
//

import SwiftUI

struct RecordingCardFilesView: View {
    @Binding var isPresented: Bool
    var safeAreaTop: CGFloat = 0
    
    @ObservedObject private var bluetoothManager = BluetoothManager.shared
    @ObservedObject private var syncService = RecordingCardSyncService.shared
    @State private var showSettings = false
    @State private var isRefreshing = false
    @State private var selectedFiles: Set<String> = []
    @State private var mergedFiles: [MergedAudioFile] = []
    
    private var connectedDevice: BluetoothDevice? {
        bluetoothManager.connectedDevice
    }
    
    var body: some View {
        ZStack {
            // 背景
            Color.hemoryBackground.ignoresSafeArea()
            
            // 背景装饰
            backgroundDecorations
            
            VStack(spacing: 0) {
                headerView
                
                if connectedDevice == nil {
                    notConnectedView
                } else if mergedFiles.isEmpty && !isRefreshing {
                    emptyFilesView
                } else {
                    fileListView
                }
            }
            
            // 同步进度遮罩
            if syncService.isSyncing {
                syncingOverlay
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(edges: .bottom)
        .fullScreenCover(isPresented: $showSettings) {
            RecordingCardSettingsView(isPresented: $showSettings, safeAreaTop: safeAreaTop)
        }
        .onAppear {
            if connectedDevice != nil {
                refreshFileList()
            }
        }
        .onChange(of: bluetoothManager.remoteFiles) { _ in
            updateMergedFiles()
        }
        .onChange(of: syncService.syncTasks) { _ in
            // 同步任务状态变化时刷新文件列表
            updateMergedFiles()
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
        VStack(spacing: 0) {
            HStack {
                // 返回按钮
                Button { isPresented = false } label: {
                    GlassButton(icon: "chevron.left") {
                        isPresented = false
                    }
                }
                
                Spacer()
                
                // 标题和设备状态
                VStack(spacing: 2) {
                    Text("录音卡文件")
                        .font(HemoryFont.headline())
                        .foregroundColor(.white)
                    
                    if let device = connectedDevice {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color.hemoryGreen)
                                .frame(width: 6, height: 6)
                            Text(device.name)
                                .font(HemoryFont.small())
                                .foregroundColor(.hemoryGray400)
                        }
                    }
                }
                
                Spacer()
                
                // 设置按钮
                GlassButton(icon: "gearshape.fill") {
                    showSettings = true
                }
            }
            .padding(.horizontal, HemorySpacing.md)
            .padding(.top, safeAreaTop + HemorySpacing.sm)
            .padding(.bottom, HemorySpacing.sm)
            
            // 设备信息栏
            if let device = connectedDevice {
                deviceInfoBar(device)
            }
        }
    }
    
    // MARK: - Device Info Bar
    private func deviceInfoBar(_ device: BluetoothDevice) -> some View {
        HStack(spacing: HemorySpacing.lg) {
            // 电量
            HStack(spacing: 6) {
                Image(systemName: batteryIcon(level: device.batteryLevel ?? 0))
                    .font(.system(size: 14))
                    .foregroundColor(batteryColor(level: device.batteryLevel ?? 0))
                Text("\(device.batteryLevel ?? 0)%")
                    .font(HemoryFont.small())
                    .foregroundColor(.hemoryGray300)
            }
            
            // 存储
            if let used = device.storageUsed, let total = device.storageTotal, total > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "internaldrive.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.hemoryGray500)
                    Text("\(formatStorage(used))/\(formatStorage(total))")
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray300)
                }
            }
            
            // 文件数量
            HStack(spacing: 6) {
                Image(systemName: "doc.fill")
                    .font(.system(size: 12))
                    .foregroundColor(.hemoryGray500)
                Text("\(mergedFiles.count) 个文件")
                    .font(HemoryFont.small())
                    .foregroundColor(.hemoryGray300)
            }
            
            Spacer()
            
            // 刷新按钮
            Button {
                refreshFileList()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14))
                    .foregroundColor(.hemoryBlue)
                    .rotationEffect(.degrees(isRefreshing ? 360 : 0))
                    .animation(isRefreshing ? .linear(duration: 1).repeatForever(autoreverses: false) : .default, value: isRefreshing)
            }
            .disabled(isRefreshing)
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.vertical, HemorySpacing.sm)
        .background(Color.white.opacity(0.03))
    }
    
    // MARK: - File List View
    private var fileListView: some View {
        VStack(spacing: 0) {
            // 操作栏
            if !selectedFiles.isEmpty {
                selectionActionBar
            }
            
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: HemorySpacing.xs) {
                    ForEach(mergedFiles) { file in
                        fileRow(file)
                    }
                }
                .padding(.horizontal, HemorySpacing.md)
                .padding(.vertical, HemorySpacing.sm)
                .padding(.bottom, 100)
            }
            
            // 底部同步按钮
            if !mergedFiles.isEmpty {
                syncAllButton
            }
        }
    }
    
    // MARK: - File Row
    private func fileRow(_ file: MergedAudioFile) -> some View {
        let isSelected = selectedFiles.contains(file.id)
        let canSelect = file.status == .notSynced // 只有未同步的文件可以选择
        
        return Button {
            if canSelect {
                toggleSelection(file)
            }
        } label: {
            HStack(spacing: HemorySpacing.sm) {
                // 选择指示器（只有未同步的文件显示）
                if canSelect {
                    ZStack {
                        Circle()
                            .stroke(isSelected ? Color.hemoryBlue : Color.hemoryGray600, lineWidth: 1.5)
                            .frame(width: 22, height: 22)
                        
                        if isSelected {
                            Circle()
                                .fill(Color.hemoryBlue)
                                .frame(width: 22, height: 22)
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                } else {
                    // 占位符保持对齐
                    Color.clear.frame(width: 22, height: 22)
                }
                
                // 文件图标
                ZStack {
                    RoundedRectangle(cornerRadius: HemoryRadius.sm)
                        .fill(statusIconBackground(file.status))
                        .frame(width: 44, height: 44)
                    
                    Image(systemName: statusIcon(file.status))
                        .font(.system(size: 18))
                        .foregroundColor(statusIconColor(file.status))
                }
                
                // 文件信息
                VStack(alignment: .leading, spacing: 4) {
                    Text(file.filename)
                        .font(HemoryFont.body())
                        .foregroundColor(.white)
                        .lineLimit(1)
                    
                    HStack(spacing: HemorySpacing.sm) {
                        Text(formatDuration(file.duration))
                            .font(HemoryFont.small())
                            .foregroundColor(.hemoryGray500)
                        
                        Text("·")
                            .foregroundColor(.hemoryGray600)
                        
                        Text(formatFileSize(file.size))
                            .font(HemoryFont.small())
                            .foregroundColor(.hemoryGray500)
                        
                        Text("·")
                            .foregroundColor(.hemoryGray600)
                        
                        Text(formatDate(file.createdAt))
                            .font(HemoryFont.small())
                            .foregroundColor(.hemoryGray500)
                    }
                }
                
                Spacer()
                
                // 状态标签
                statusLabel(file.status)
            }
            .padding(HemorySpacing.sm)
            .background(
                RoundedRectangle(cornerRadius: HemoryRadius.md)
                    .fill(isSelected ? Color.hemoryBlue.opacity(0.1) : Color.white.opacity(0.03))
                    .overlay(
                        RoundedRectangle(cornerRadius: HemoryRadius.md)
                            .stroke(isSelected ? Color.hemoryBlue.opacity(0.3) : Color.clear, lineWidth: 1)
                    )
            )
        }
        .buttonStyle(PlainButtonStyle())
        .disabled(!canSelect)
    }
    
    // MARK: - Status Helpers
    @ViewBuilder
    private func statusLabel(_ status: FileStatus) -> some View {
        switch status {
        case .synced:
            Text("已同步")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGreen)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.hemoryGreen.opacity(0.15))
                .clipShape(Capsule())
        case .notSynced:
            Text("未同步")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryYellow)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.hemoryYellow.opacity(0.15))
                .clipShape(Capsule())
        case .deletedOnCard:
            Text("卡中已删除")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray400)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.hemoryGray600.opacity(0.3))
                .clipShape(Capsule())
        }
    }
    
    private func statusIcon(_ status: FileStatus) -> String {
        switch status {
        case .synced: return "checkmark.circle.fill"
        case .notSynced: return "waveform"
        case .deletedOnCard: return "trash.fill"
        }
    }
    
    private func statusIconColor(_ status: FileStatus) -> Color {
        switch status {
        case .synced: return .hemoryGreen
        case .notSynced: return .hemoryBlue
        case .deletedOnCard: return .hemoryGray500
        }
    }
    
    private func statusIconBackground(_ status: FileStatus) -> Color {
        switch status {
        case .synced: return Color.hemoryGreen.opacity(0.15)
        case .notSynced: return Color.hemoryBlue.opacity(0.15)
        case .deletedOnCard: return Color.hemoryGray600.opacity(0.2)
        }
    }
    
    // MARK: - Selection Action Bar
    private var selectionActionBar: some View {
        HStack {
            Text("已选择 \(selectedFiles.count) 个文件")
                .font(HemoryFont.caption())
                .foregroundColor(.hemoryGray300)
            
            Spacer()
            
            Button {
                selectedFiles.removeAll()
            } label: {
                Text("取消选择")
                    .font(HemoryFont.small())
                    .foregroundColor(.hemoryGray400)
            }
            
            Button {
                syncSelectedFiles()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 14))
                    Text("同步选中")
                        .font(HemoryFont.caption())
                }
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.hemoryBlue)
                .clipShape(Capsule())
            }
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.vertical, HemorySpacing.sm)
        .background(Color.hemoryCard)
    }
    
    // MARK: - Sync All Button
    private var syncAllButton: some View {
        VStack(spacing: 0) {
            Divider().background(Color.hemoryGray800)
            
            HStack(spacing: HemorySpacing.md) {
                let unsyncedCount = mergedFiles.filter { $0.status == .notSynced }.count
                
                VStack(alignment: .leading, spacing: 2) {
                    Text("未同步文件")
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray400)
                    Text("\(unsyncedCount) 个待同步")
                        .font(HemoryFont.caption())
                        .foregroundColor(.white)
                }
                
                Spacer()
                
                Button {
                    syncAllFiles()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.doc.fill")
                            .font(.system(size: 16))
                        Text("同步全部")
                            .font(HemoryFont.body())
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(
                        LinearGradient.hemoryPrimaryGradient
                    )
                    .clipShape(Capsule())
                }
                .disabled(unsyncedCount == 0)
                .opacity(unsyncedCount == 0 ? 0.5 : 1)
            }
            .padding(.horizontal, HemorySpacing.md)
            .padding(.vertical, HemorySpacing.md)
            .background(Color.hemoryCard)
        }
    }
    
    // MARK: - Not Connected View
    private var notConnectedView: some View {
        VStack(spacing: HemorySpacing.lg) {
            Spacer()
            
            ZStack {
                Circle()
                    .fill(Color.hemoryGray800.opacity(0.5))
                    .frame(width: 120, height: 120)
                
                Image(systemName: "antenna.radiowaves.left.and.right.slash")
                    .font(.system(size: 48))
                    .foregroundColor(.hemoryGray500)
            }
            
            VStack(spacing: HemorySpacing.sm) {
                Text("未连接录音卡")
                    .font(HemoryFont.headline())
                    .foregroundColor(.white)
                
                Text("请先连接录音卡设备以查看文件列表")
                    .font(HemoryFont.body())
                    .foregroundColor(.hemoryGray500)
                    .multilineTextAlignment(.center)
            }
            
            Button {
                showSettings = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "link")
                        .font(.system(size: 16))
                    Text("连接设备")
                        .font(HemoryFont.body())
                }
                .foregroundColor(.white)
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
                .background(LinearGradient.hemoryPrimaryGradient)
                .clipShape(Capsule())
            }
            
            Spacer()
        }
        .padding(.horizontal, HemorySpacing.xl)
    }
    
    // MARK: - Empty Files View
    private var emptyFilesView: some View {
        VStack(spacing: HemorySpacing.lg) {
            Spacer()
            
            ZStack {
                Circle()
                    .fill(Color.hemoryGray800.opacity(0.5))
                    .frame(width: 120, height: 120)
                
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 48))
                    .foregroundColor(.hemoryGray500)
            }
            
            VStack(spacing: HemorySpacing.sm) {
                Text("暂无文件")
                    .font(HemoryFont.headline())
                    .foregroundColor(.white)
                
                Text("录音卡中没有可同步的音频文件")
                    .font(HemoryFont.body())
                    .foregroundColor(.hemoryGray500)
                    .multilineTextAlignment(.center)
            }
            
            Button {
                refreshFileList()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 16))
                    Text("刷新列表")
                        .font(HemoryFont.body())
                }
                .foregroundColor(.hemoryBlue)
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
                .background(Color.hemoryBlue.opacity(0.15))
                .clipShape(Capsule())
            }
            
            Spacer()
        }
        .padding(.horizontal, HemorySpacing.xl)
    }
    
    // MARK: - Syncing Overlay
    private var syncingOverlay: some View {
        ZStack {
            Color.black.opacity(0.7).ignoresSafeArea()
            
            VStack(spacing: HemorySpacing.lg) {
                // 进度环
                ZStack {
                    Circle()
                        .stroke(Color.hemoryGray700, lineWidth: 4)
                        .frame(width: 80, height: 80)
                    
                    Circle()
                        .trim(from: 0, to: syncService.currentProgress?.overallProgress ?? 0)
                        .stroke(Color.hemoryBlue, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .frame(width: 80, height: 80)
                        .rotationEffect(.degrees(-90))
                    
                    Text("\(Int((syncService.currentProgress?.overallProgress ?? 0) * 100))%")
                        .font(HemoryFont.headline())
                        .foregroundColor(.white)
                }
                
                // 当前文件信息
                if let progress = syncService.currentProgress {
                    VStack(spacing: 4) {
                        Text("正在同步 \(progress.currentFileIndex)/\(progress.totalFiles)")
                            .font(HemoryFont.body())
                            .foregroundColor(.white)
                        
                        Text(progress.currentFileName)
                            .font(HemoryFont.small())
                            .foregroundColor(.hemoryGray400)
                            .lineLimit(1)
                        
                        Text(progress.speedString)
                            .font(HemoryFont.caption())
                            .foregroundColor(.hemoryGray500)
                    }
                } else {
                    Text("正在同步文件...")
                        .font(HemoryFont.body())
                        .foregroundColor(.hemoryGray300)
                }
                
                // WiFi 加速按钮
                HStack(spacing: HemorySpacing.md) {
                    Button {
                        Task {
                            if syncService.isWiFiMode {
                                try? await syncService.disableWiFiMode()
                            } else {
                                try? await syncService.enableWiFiMode()
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: syncService.isWiFiMode ? "wifi" : "wifi.slash")
                                .font(.system(size: 14))
                            Text(syncService.isWiFiMode ? "WiFi 加速中" : "WiFi 加速")
                                .font(HemoryFont.small())
                        }
                        .foregroundColor(syncService.isWiFiMode ? .hemoryGreen : .hemoryGray300)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(syncService.isWiFiMode ? Color.hemoryGreen.opacity(0.2) : Color.white.opacity(0.1))
                        .clipShape(Capsule())
                    }
                    
                    Button {
                        syncService.stopSync()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "xmark")
                                .font(.system(size: 14))
                            Text("取消")
                                .font(HemoryFont.small())
                        }
                        .foregroundColor(.hemoryRed)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.hemoryRed.opacity(0.2))
                        .clipShape(Capsule())
                    }
                }
            }
            .padding(HemorySpacing.xl)
            .background(Color.hemoryCard)
            .clipShape(RoundedRectangle(cornerRadius: HemoryRadius.lg))
        }
    }
    
    // MARK: - Actions
    private func refreshFileList() {
        isRefreshing = true
        Task {
            // 先断开再重连设备
            if bluetoothManager.connectedDevice != nil {
                bluetoothManager.disconnect()
                try? await Task.sleep(for: .milliseconds(500))
                bluetoothManager.tryAutoReconnect()
                try? await Task.sleep(for: .seconds(2))
            }
            
            // 使用任务队列获取文件列表
            let task = RecordingCardFileListTask(priority: .normal)
            await TaskQueueService.shared.enqueue(task)
            try? await Task.sleep(for: .seconds(3))
            updateMergedFiles()
            isRefreshing = false
        }
    }
    
    private func updateMergedFiles() {
        mergedFiles = bluetoothManager.getMergedFileList()
    }
    
    private func toggleSelection(_ file: MergedAudioFile) {
        if selectedFiles.contains(file.id) {
            selectedFiles.remove(file.id)
        } else {
            selectedFiles.insert(file.id)
        }
    }
    
    private func syncSelectedFiles() {
        let filesToSync = mergedFiles.filter { selectedFiles.contains($0.id) && $0.status == .notSynced }
        guard !filesToSync.isEmpty else { return }
        
        // 获取对应的 RemoteAudioFile
        let remoteFiles = filesToSync.compactMap { $0.remoteFile }
        guard !remoteFiles.isEmpty else { return }
        
        // 使用任务队列同步文件，优先级为 normal (1)
        let task = RecordingCardSyncTask(
            fileIds: remoteFiles.map { $0.id },
            fileNames: remoteFiles.map { $0.filename },
            priority: .normal
        )
        Task {
            await TaskQueueService.shared.enqueue(task)
            // 同步完成后刷新列表
            try? await Task.sleep(for: .seconds(1))
            updateMergedFiles()
        }
        selectedFiles.removeAll()
    }
    
    private func syncAllFiles() {
        let filesToSync = mergedFiles.filter { $0.status == .notSynced }
        guard !filesToSync.isEmpty else { return }
        
        // 获取对应的 RemoteAudioFile
        let remoteFiles = filesToSync.compactMap { $0.remoteFile }
        guard !remoteFiles.isEmpty else { return }
        
        // 使用任务队列同步所有文件，优先级为 normal (1)
        let task = RecordingCardSyncTask(
            fileIds: remoteFiles.map { $0.id },
            fileNames: remoteFiles.map { $0.filename },
            priority: .normal
        )
        Task {
            await TaskQueueService.shared.enqueue(task)
            // 同步完成后刷新列表
            try? await Task.sleep(for: .seconds(1))
            updateMergedFiles()
        }
    }
    
    // MARK: - Helpers
    private func batteryIcon(level: Int) -> String {
        switch level {
        case 0..<20: return "battery.0"
        case 20..<50: return "battery.25"
        case 50..<75: return "battery.50"
        case 75..<100: return "battery.75"
        default: return "battery.100"
        }
    }
    
    private func batteryColor(level: Int) -> Color {
        switch level {
        case 0..<20: return .hemoryRed
        case 20..<50: return .hemoryYellow
        default: return .hemoryGreen
        }
    }
    
    private func formatStorage(_ bytes: Int) -> String {
        let gb = Double(bytes) / 1_073_741_824
        if gb >= 1 {
            return String(format: "%.1fGB", gb)
        }
        let mb = Double(bytes) / 1_048_576
        return String(format: "%.0fMB", mb)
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
    
    private func formatFileSize(_ bytes: Int) -> String {
        let mb = Double(bytes) / 1_048_576
        if mb >= 1 {
            return String(format: "%.1fMB", mb)
        }
        let kb = Double(bytes) / 1024
        return String(format: "%.0fKB", kb)
    }
    
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter.string(from: date)
    }
}
