//
//  MemoriesListView.swift
//  Hemory Watch App
//
//  v4.0 Memories list with new theme
//  Shows grouped recordings (main + segments combined)
//

import SwiftUI

struct MemoriesListView: View {
    @ObservedObject var viewModel: RecordingViewModel
    @Binding var selectedRecordingIndex: Int?
    @Binding var showSettings: Bool
    var onBack: (() -> Void)?
    
    // Selected group for detail view
    @State private var selectedGroup: RecordingGroup?

    var body: some View {
        ZStack {
            // Background - 填满整个屏幕
            AuraTheme.backgroundGradient
                .ignoresSafeArea()

            // 主内容
            VStack(spacing: 0) {
                // 固定 Header
                HStack {
                    AuraCornerButton(icon: "chevron.down", color: AuraTheme.lavender) {
                        onBack?()
                    }

                    Spacer()

                    Text("MEMORIES")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(1)
                        .foregroundColor(AuraTheme.lavender.opacity(0.8))

                    Spacer()

                    // Placeholder for balance
                    Color.clear
                        .frame(width: 28, height: 28)
                }
                .padding(.horizontal, 12)
                .padding(.top, 30)
                .padding(.bottom, 6)

                // 滚动内容区域
                ScrollView {
                    VStack(spacing: 8) {
                        if viewModel.recordingGroups.isEmpty {
                            // Empty state
                            VStack(spacing: 12) {
                                Circle()
                                    .fill(AuraTheme.lavender.opacity(0.2))
                                    .frame(width: 40, height: 40)
                                    .overlay(
                                        Circle()
                                            .fill(AuraTheme.amber.opacity(0.5))
                                            .frame(width: 16, height: 16)
                                    )

                                Text("No memories yet")
                                    .font(.system(size: 13))
                                    .foregroundColor(.white.opacity(0.4))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 30)
                        } else {
                            // Recording groups list
                            ForEach(viewModel.recordingGroups) { group in
                                MemoryGroupRow(
                                    group: group,
                                    onTap: {
                                        selectedGroup = group
                                    },
                                    onDelete: {
                                        viewModel.deleteRecordingGroup(group)
                                    }
                                )
                            }
                        }

                        // Settings button
                        Button(action: { showSettings = true }) {
                            Text("Settings")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(AuraTheme.lavender.opacity(0.9))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(AuraTheme.lavender.opacity(0.15))
                                .cornerRadius(10)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(AuraTheme.lavender.opacity(0.3), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 8)
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
            }
        }
        .gesture(
            DragGesture(minimumDistance: 30)
                .onEnded { value in
                    // Swipe down to go back
                    if value.translation.height > 30 {
                        onBack?()
                    }
                }
        )
        .sheet(isPresented: Binding(
            get: { selectedGroup != nil },
            set: { if !$0 { selectedGroup = nil } }
        )) {
            if let group = selectedGroup {
                AuraPlaybackDetailView(
                    group: group,
                    viewModel: viewModel,
                    onDelete: {
                        viewModel.deleteRecordingGroup(group)
                        selectedGroup = nil
                    },
                    onSync: {
                        viewModel.syncRecordingGroup(group)
                    },
                    isSyncing: viewModel.isGroupSyncing(group),
                    syncProgress: viewModel.syncProgress
                )
            }
        }
    }
}

// MARK: - Memory Group Row (displays grouped recordings)
struct MemoryGroupRow: View {
    let group: RecordingGroup
    var onTap: () -> Void
    var onDelete: () -> Void

    @State private var offset: CGFloat = 0
    @State private var showDelete = false

    private let deleteWidth: CGFloat = 60

    var body: some View {
        ZStack(alignment: .trailing) {
            // Delete button (behind)
            if showDelete {
                Button(action: {
                    withAnimation {
                        onDelete()
                    }
                }) {
                    Text("Delete")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white)
                        .frame(width: deleteWidth, height: 46)
                        .background(Color(red: 0.78, green: 0.31, blue: 0.31))
                        .cornerRadius(10)
                }
                .buttonStyle(.plain)
            }

            // Main content
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(formatRecordingTime(group.mainRecording.createdAt))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(AuraTheme.amber.opacity(0.9))

                    HStack(spacing: 4) {
                        Text("• \(formatDuration(group.totalDuration))")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.5))
                        
                        // Show segment count if there are segments
                        if group.totalCount > 1 {
                            Text("(\(group.totalCount) parts)")
                                .font(.system(size: 10))
                                .foregroundColor(AuraTheme.lavender.opacity(0.6))
                        }
                    }
                }

                Spacer()

                // Sync status
                if group.allSynced {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(AuraTheme.softGreen.opacity(0.8))
                } else if group.mainRecording.syncStatus == .synced || group.segments.contains(where: { $0.syncStatus == .synced }) {
                    // Partially synced
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(AuraTheme.amber.opacity(0.8))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.05))
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(AuraTheme.lavender.opacity(0.2), lineWidth: 1)
            )
            .offset(x: offset)
            .gesture(
                DragGesture(minimumDistance: 20)
                    .onChanged { value in
                        if value.translation.width < 0 {
                            offset = max(value.translation.width, -deleteWidth)
                        } else if showDelete {
                            offset = min(0, -deleteWidth + value.translation.width)
                        }
                    }
                    .onEnded { value in
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            if value.translation.width < -30 {
                                offset = -deleteWidth
                                showDelete = true
                            } else {
                                offset = 0
                                showDelete = false
                            }
                        }
                    }
            )
            .onTapGesture {
                if showDelete {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        offset = 0
                        showDelete = false
                    }
                } else {
                    onTap()
                }
            }
        }
    }

    private func formatRecordingTime(_ date: Date) -> String {
        let calendar = Calendar.current

        if calendar.isDateInToday(date) {
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            return "Today \(formatter.string(from: date))"
        } else if calendar.isDateInYesterday(date) {
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            return "Yesterday \(formatter.string(from: date))"
        } else {
            let formatter = DateFormatter()
            formatter.dateFormat = "M/d HH:mm"
            return formatter.string(from: date)
        }
    }

    private func formatDuration(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        } else {
            return String(format: "%d:%02d", minutes, secs)
        }
    }
}

#Preview {
    MemoriesListView(
        viewModel: RecordingViewModel(),
        selectedRecordingIndex: .constant(nil),
        showSettings: .constant(false)
    )
}
