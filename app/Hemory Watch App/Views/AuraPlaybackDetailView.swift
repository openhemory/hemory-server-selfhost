//
//  AuraPlaybackDetailView.swift
//  Hemory Watch App
//
//  v4.0 Playback detail view with new theme
//  Supports multi-segment recordings with segment navigation
//

import SwiftUI
import Combine
import AVFoundation

struct AuraPlaybackDetailView: View {
    let recordingGroup: RecordingGroup?  // Full group for multi-segment support
    let recording: Recording  // Main recording (for backwards compatibility)
    var onDelete: (() -> Void)?
    var onSync: (() -> Void)?
    var isSyncing: Bool
    var syncProgress: Double
    @Environment(\.dismiss) var dismiss
    @StateObject private var player = AuraAudioPlayer()
    
    // Current segment index (0 = main, 1+ = segments)
    @State private var currentSegmentIndex: Int = 0
    
    /// All recordings in order (main first, then segments)
    private var allRecordings: [Recording] {
        recordingGroup?.allRecordings ?? [recording]
    }
    
    /// Current recording being played
    private var currentRecording: Recording {
        guard currentSegmentIndex < allRecordings.count else { return recording }
        return allRecordings[currentSegmentIndex]
    }
    
    /// URL for current recording
    private var currentRecordingURL: URL {
        let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsPath
            .appendingPathComponent("rec_files", isDirectory: true)
            .appendingPathComponent(currentRecording.fileName)
    }
    
    /// Total duration of all segments
    private var totalDuration: Int {
        recordingGroup?.totalDuration ?? recording.duration
    }
    
    /// Number of segments
    private var segmentCount: Int {
        recordingGroup?.totalCount ?? 1
    }
    
    /// Calculate cumulative time offset for current segment
    private var cumulativeTimeOffset: Int {
        var offset = 0
        for i in 0..<currentSegmentIndex {
            if i < allRecordings.count {
                offset += allRecordings[i].duration
            }
        }
        return offset
    }
    
    /// Global playback time (across all segments)
    private var globalCurrentTime: Int {
        cumulativeTimeOffset + player.currentTime
    }
    
    /// Can navigate to previous segment
    private var canGoPrevious: Bool {
        currentSegmentIndex > 0
    }
    
    /// Can navigate to next segment
    private var canGoNext: Bool {
        currentSegmentIndex < allRecordings.count - 1
    }

    init(recording: Recording, recordingURL: URL? = nil, totalDuration: Int? = nil, segmentCount: Int? = nil, onDelete: (() -> Void)? = nil, onSync: (() -> Void)? = nil, isSyncing: Bool = false, syncProgress: Double = 0) {
        self.recording = recording
        self.recordingGroup = nil
        self.onDelete = onDelete
        self.onSync = onSync
        self.isSyncing = isSyncing
        self.syncProgress = syncProgress
    }
    
    init(group: RecordingGroup, onDelete: (() -> Void)? = nil, onSync: (() -> Void)? = nil, isSyncing: Bool = false, syncProgress: Double = 0) {
        self.recordingGroup = group
        self.recording = group.mainRecording
        self.onDelete = onDelete
        self.onSync = onSync
        self.isSyncing = isSyncing
        self.syncProgress = syncProgress
    }

    var body: some View {
        GeometryReader { geometry in
            let screenSize = min(geometry.size.width, geometry.size.height)

            ZStack {
                // Background
                AuraTheme.backgroundGradient
                    .edgesIgnoringSafeArea(.all)

                VStack(spacing: 0) {
                    // Top row: Back button
                    HStack {
                        AuraCornerButton(icon: "chevron.down", color: AuraTheme.lavender) {
                            player.stop()
                            dismiss()
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 30)

                    // Recording info - show segment info when multiple
                    VStack(spacing: 3) {
                        Text(formatDateTime(recording.startTime))
                            .font(.system(size: screenSize * 0.075, weight: .medium))
                            .foregroundColor(AuraTheme.amber.opacity(0.9))

                        if segmentCount > 1 {
                            // Show current segment info
                            Text("Part \(currentSegmentIndex + 1)/\(segmentCount)")
                                .font(.system(size: screenSize * 0.05, weight: .medium))
                                .foregroundColor(AuraTheme.lavender.opacity(0.8))
                        } else {
                            Text(recording.fileName)
                                .font(.system(size: screenSize * 0.045))
                                .foregroundColor(.white.opacity(0.4))
                                .lineLimit(1)
                        }
                    }
                    .padding(.top, 10)

                    Spacer()

                    // Playback controls with segment navigation
                    AuraPlaybackControls(
                        isPlaying: $player.isPlaying,
                        currentTime: $player.currentTime,
                        duration: currentRecording.duration,
                        screenSize: screenSize,
                        isSyncing: isSyncing,
                        syncProgress: syncProgress,
                        hasMultipleSegments: segmentCount > 1,
                        canGoPrevious: canGoPrevious,
                        canGoNext: canGoNext,
                        onPlayPause: {
                            if player.isPlaying {
                                player.pause()
                            } else {
                                player.play(url: currentRecordingURL)
                            }
                        },
                        onPreviousSegment: {
                            if canGoPrevious {
                                player.stop()
                                currentSegmentIndex -= 1
                            }
                        },
                        onNextSegment: {
                            if canGoNext {
                                player.stop()
                                currentSegmentIndex += 1
                            }
                        }
                    )

                    Spacer()

                    // Duration display with global time
                    AuraDurationDisplay(
                        currentTime: globalCurrentTime,
                        duration: totalDuration,
                        segmentInfo: segmentCount > 1 ? (current: currentSegmentIndex + 1, total: segmentCount, segmentTime: player.currentTime, segmentDuration: currentRecording.duration) : nil,
                        isPlaying: player.isPlaying,
                        screenSize: screenSize
                    )
                    .padding(.bottom, 10)

                    // Bottom row: Delete and Sync
                    HStack {
                        // Delete button
                        AuraCornerButton(
                            icon: "trash",
                            color: Color(red: 0.78, green: 0.39, blue: 0.39)
                        ) {
                            player.stop()
                            onDelete?()
                            dismiss()
                        }

                        Spacer()

                        // Sync status
                        AuraCornerButton(
                            icon: (recordingGroup?.allSynced ?? recording.isSynced) ? "checkmark" : "arrow.triangle.2.circlepath",
                            color: (recordingGroup?.allSynced ?? recording.isSynced) ? AuraTheme.softGreen : AuraTheme.lavender
                        ) {
                            // Trigger sync if not already synced
                            if !(recordingGroup?.allSynced ?? recording.isSynced) {
                                onSync?()
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 30)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .edgesIgnoringSafeArea(.all)
        .navigationBarHidden(true)
        .onDisappear {
            player.stop()
        }
        .onChange(of: player.didFinishPlaying) { _, finished in
            // Auto-advance to next segment when current finishes
            if finished && canGoNext {
                currentSegmentIndex += 1
                player.play(url: currentRecordingURL)
            }
        }
    }

    private func formatDateTime(_ date: Date) -> String {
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
}

// MARK: - Aura Playback Controls
struct AuraPlaybackControls: View {
    @Binding var isPlaying: Bool
    @Binding var currentTime: Int
    let duration: Int
    let screenSize: CGFloat
    var isSyncing: Bool = false
    var syncProgress: Double = 0
    var hasMultipleSegments: Bool = false
    var canGoPrevious: Bool = false
    var canGoNext: Bool = false
    let onPlayPause: () -> Void
    let onPreviousSegment: () -> Void
    let onNextSegment: () -> Void

    @State private var syncAnimating = false

    private var progress: CGFloat {
        guard duration > 0 else { return 0 }
        return CGFloat(currentTime) / CGFloat(duration)
    }

    var body: some View {
        let ringSize = screenSize * 0.32
        let buttonSize = screenSize * 0.22
        let skipSize = screenSize * 0.17

        VStack(spacing: screenSize * 0.04) {
            HStack(spacing: screenSize * 0.06) {
                // Previous segment / Skip backward button
                Button(action: onPreviousSegment) {
                    if hasMultipleSegments {
                        Image(systemName: "backward.end.fill")
                            .font(.system(size: screenSize * 0.045, weight: .semibold))
                            .foregroundColor(canGoPrevious ? AuraTheme.lavender.opacity(0.9) : AuraTheme.lavender.opacity(0.3))
                    } else {
                        Text("-15")
                            .font(.system(size: screenSize * 0.045, weight: .semibold))
                            .foregroundColor(AuraTheme.lavender.opacity(0.9))
                    }
                }
                .frame(width: skipSize, height: skipSize)
                .background(AuraTheme.lavender.opacity(0.15))
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .stroke(AuraTheme.lavender.opacity(0.3), lineWidth: 1)
                )
                .buttonStyle(.plain)
                .opacity(isSyncing ? 0.3 : 1)
                .disabled(isSyncing || (hasMultipleSegments && !canGoPrevious))

                // Progress ring with play/pause button
                ZStack {
                    // Background ring
                    Circle()
                        .stroke(AuraTheme.lavender.opacity(0.2), lineWidth: 2)
                        .frame(width: ringSize, height: ringSize)

                    // Progress ring (playback or sync)
                    if isSyncing {
                        // Sync progress ring (real progress)
                        Circle()
                            .trim(from: 0, to: CGFloat(syncProgress))
                            .stroke(AuraTheme.softGreen.opacity(0.8), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .frame(width: ringSize, height: ringSize)
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.2), value: syncProgress)
                    } else {
                        // Playback progress ring
                        Circle()
                            .trim(from: 0, to: progress)
                            .stroke(AuraTheme.amber.opacity(0.8), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .frame(width: ringSize, height: ringSize)
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.3), value: progress)
                    }

                    // Play/Pause button or Sync icon
                    Button(action: {
                        if !isSyncing {
                            onPlayPause()
                        }
                    }) {
                        ZStack {
                            if isSyncing {
                                // Sync icon
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: buttonSize * 0.4, weight: .semibold))
                                    .foregroundColor(AuraTheme.deepBlue)
                                    .rotationEffect(.degrees(syncAnimating ? 360 : 0))
                            } else if isPlaying {
                                // Pause icon
                                HStack(spacing: buttonSize * 0.1) {
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(AuraTheme.deepBlue)
                                        .frame(width: buttonSize * 0.12, height: buttonSize * 0.4)
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(AuraTheme.deepBlue)
                                        .frame(width: buttonSize * 0.12, height: buttonSize * 0.4)
                                }
                            } else {
                                // Play icon
                                AuraPlayIcon()
                                    .fill(AuraTheme.deepBlue)
                                    .frame(width: buttonSize * 0.3, height: buttonSize * 0.35)
                                    .offset(x: buttonSize * 0.03)
                            }
                        }
                        .frame(width: buttonSize, height: buttonSize)
                        .background(isSyncing ? AuraTheme.softGreen.opacity(0.85) : AuraTheme.amber.opacity(0.85))
                        .clipShape(Circle())
                        .shadow(color: (isSyncing ? AuraTheme.softGreen : AuraTheme.amber).opacity(0.3), radius: 10)
                    }
                    .buttonStyle(.plain)
                    .disabled(isSyncing)
                }

                // Next segment / Skip forward button
                Button(action: onNextSegment) {
                    if hasMultipleSegments {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: screenSize * 0.045, weight: .semibold))
                            .foregroundColor(canGoNext ? AuraTheme.lavender.opacity(0.9) : AuraTheme.lavender.opacity(0.3))
                    } else {
                        Text("+15")
                            .font(.system(size: screenSize * 0.045, weight: .semibold))
                            .foregroundColor(AuraTheme.lavender.opacity(0.9))
                    }
                }
                .frame(width: skipSize, height: skipSize)
                .background(AuraTheme.lavender.opacity(0.15))
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .stroke(AuraTheme.lavender.opacity(0.3), lineWidth: 1)
                )
                .buttonStyle(.plain)
                .opacity(isSyncing ? 0.3 : 1)
                .disabled(isSyncing || (hasMultipleSegments && !canGoNext))
            }

            // Sync progress text (below buttons)
            if isSyncing {
                Text("\(Int(syncProgress * 100))%")
                    .font(.system(size: screenSize * 0.055, weight: .medium))
                    .foregroundColor(AuraTheme.softGreen.opacity(0.9))
            }
        }
        .onChange(of: isSyncing) { _, newValue in
            if newValue {
                startSyncAnimation()
            } else {
                stopSyncAnimation()
            }
        }
        .onAppear {
            if isSyncing {
                startSyncAnimation()
            }
        }
    }

    private func startSyncAnimation() {
        syncAnimating = false
        // Animate icon rotation
        withAnimation(.linear(duration: 1.5).repeatForever(autoreverses: false)) {
            syncAnimating = true
        }
    }

    private func stopSyncAnimation() {
        syncAnimating = false
    }
}

// MARK: - Play Icon Shape
struct AuraPlayIcon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Duration Display
struct AuraDurationDisplay: View {
    let currentTime: Int
    let duration: Int
    var segmentInfo: (current: Int, total: Int, segmentTime: Int, segmentDuration: Int)?
    let isPlaying: Bool
    let screenSize: CGFloat

    var body: some View {
        VStack(spacing: 2) {
            // Global time display
            if isPlaying || currentTime > 0 {
                Text("\(formatTime(currentTime)) / \(formatTime(duration))")
                    .font(.system(size: screenSize * 0.07, weight: .medium, design: .rounded))
                    .foregroundColor(AuraTheme.amber.opacity(0.9))
                    .monospacedDigit()
            } else {
                Text(formatTime(duration))
                    .font(.system(size: screenSize * 0.07, weight: .medium, design: .rounded))
                    .foregroundColor(AuraTheme.amber.opacity(0.9))
                    .monospacedDigit()
            }
            
            // Show segment info when playing multi-segment recording
            if let info = segmentInfo {
                Text("Part \(info.current): \(formatTime(info.segmentTime))/\(formatTime(info.segmentDuration))")
                    .font(.system(size: screenSize * 0.04))
                    .foregroundColor(AuraTheme.lavender.opacity(0.7))
                    .monospacedDigit()
            }
        }
    }

    private func formatTime(_ seconds: Int) -> String {
        let mins = seconds / 60
        let secs = seconds % 60

        if seconds < 60 {
            return "\(seconds)s"
        } else if seconds < 3600 {
            return String(format: "%d:%02d", mins, secs)
        } else {
            let hours = seconds / 3600
            let mins = (seconds % 3600) / 60
            let secs = seconds % 60
            return String(format: "%d:%02d:%02d", hours, mins, secs)
        }
    }
}

// MARK: - Audio Player
class AuraAudioPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var isPlaying = false
    @Published var currentTime = 0
    @Published var didFinishPlaying = false

    private var audioPlayer: AVAudioPlayer?
    private var timer: Timer?

    func play(url: URL) {
        // Reset finish flag
        didFinishPlaying = false
        
        if let player = audioPlayer, !isPlaying, player.url == url {
            player.play()
            isPlaying = true
            startTimer()
            return
        }

        do {
            // Don't change audio session category or activation state
            // Recording uses .playAndRecord which already supports playback
            // Changing category or calling setActive could interrupt recording

            audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer?.delegate = self
            audioPlayer?.prepareToPlay()
            
            // Reset current time for new file
            currentTime = 0

            audioPlayer?.play()
            isPlaying = true
            startTimer()

        } catch {
            print("Failed to play audio: \(error)")
            isPlaying = false
        }
    }

    func pause() {
        audioPlayer?.pause()
        isPlaying = false
        stopTimer()
    }

    func stop() {
        audioPlayer?.stop()
        audioPlayer = nil
        isPlaying = false
        currentTime = 0
        stopTimer()
        
        // Don't deactivate audio session here - it may interrupt ongoing recording
        // The recording uses .playAndRecord category which handles both
    }

    func skip(seconds: Int) {
        guard let player = audioPlayer else { return }

        let newTime = max(0, min(player.duration, player.currentTime + Double(seconds)))
        player.currentTime = newTime
        currentTime = Int(newTime)
    }
    
    // MARK: - AVAudioPlayerDelegate
    
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            self.isPlaying = false
            self.currentTime = 0
            self.stopTimer()
            self.didFinishPlaying = true
        }
    }

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self, let player = self.audioPlayer else { return }

            self.currentTime = Int(player.currentTime)
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    deinit {
        stop()
    }
}

#Preview {
    AuraPlaybackDetailView(recording: Recording(
        id: UUID(),
        fileName: "rec_20241210_143025.wav",
        duration: 924,
        startTime: Date(),
        fileSize: "924 KB",
        isSynced: true
    ))
}
