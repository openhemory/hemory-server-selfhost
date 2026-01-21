//
//  AuraPlaybackDetailView.swift
//  Hemory Watch App
//
//  v4.0 Playback detail view with new theme
//

import SwiftUI
import Combine
import AVFoundation

struct AuraPlaybackDetailView: View {
    let recording: Recording
    let recordingURL: URL
    var onDelete: (() -> Void)?
    var onSync: (() -> Void)?
    var isSyncing: Bool
    var syncProgress: Double
    @Environment(\.dismiss) var dismiss
    @StateObject private var player = AuraAudioPlayer()

    init(recording: Recording, recordingURL: URL? = nil, onDelete: (() -> Void)? = nil, onSync: (() -> Void)? = nil, isSyncing: Bool = false, syncProgress: Double = 0) {
        self.recording = recording
        self.onDelete = onDelete
        self.onSync = onSync
        self.isSyncing = isSyncing
        self.syncProgress = syncProgress
        if let url = recordingURL {
            self.recordingURL = url
        } else {
            let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            self.recordingURL = documentsPath
                .appendingPathComponent("rec_files", isDirectory: true)
                .appendingPathComponent(recording.fileName)
        }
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

                    // Recording info
                    VStack(spacing: 3) {
                        Text(formatDateTime(recording.startTime))
                            .font(.system(size: screenSize * 0.075, weight: .medium))
                            .foregroundColor(AuraTheme.amber.opacity(0.9))

                        Text(recording.fileName)
                            .font(.system(size: screenSize * 0.045))
                            .foregroundColor(.white.opacity(0.4))
                            .lineLimit(1)
                    }
                    .padding(.top, 10)

                    Spacer()

                    // Playback controls with progress ring (or sync progress)
                    AuraPlaybackControls(
                        isPlaying: $player.isPlaying,
                        currentTime: $player.currentTime,
                        duration: recording.duration,
                        screenSize: screenSize,
                        isSyncing: isSyncing,
                        syncProgress: syncProgress,
                        onPlayPause: {
                            if player.isPlaying {
                                player.pause()
                            } else {
                                player.play(url: recordingURL)
                            }
                        },
                        onSkipBackward: { player.skip(seconds: -15) },
                        onSkipForward: { player.skip(seconds: 15) }
                    )

                    Spacer()

                    // Duration display
                    AuraDurationDisplay(
                        currentTime: player.currentTime,
                        duration: recording.duration,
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
                            icon: recording.isSynced ? "checkmark" : "arrow.triangle.2.circlepath",
                            color: recording.isSynced ? AuraTheme.softGreen : AuraTheme.lavender
                        ) {
                            // Trigger sync if not already synced
                            if !recording.isSynced {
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
    let onPlayPause: () -> Void
    let onSkipBackward: () -> Void
    let onSkipForward: () -> Void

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
                // Skip backward button
                Button(action: onSkipBackward) {
                    Text("-15")
                        .font(.system(size: screenSize * 0.045, weight: .semibold))
                        .foregroundColor(AuraTheme.lavender.opacity(0.9))
                        .frame(width: skipSize, height: skipSize)
                        .background(AuraTheme.lavender.opacity(0.15))
                        .clipShape(Circle())
                        .overlay(
                            Circle()
                                .stroke(AuraTheme.lavender.opacity(0.3), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .opacity(isSyncing ? 0.3 : 1)
                .disabled(isSyncing)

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

                // Skip forward button
                Button(action: onSkipForward) {
                    Text("+15")
                        .font(.system(size: screenSize * 0.045, weight: .semibold))
                        .foregroundColor(AuraTheme.lavender.opacity(0.9))
                        .frame(width: skipSize, height: skipSize)
                        .background(AuraTheme.lavender.opacity(0.15))
                        .clipShape(Circle())
                        .overlay(
                            Circle()
                                .stroke(AuraTheme.lavender.opacity(0.3), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .opacity(isSyncing ? 0.3 : 1)
                .disabled(isSyncing)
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
    let isPlaying: Bool
    let screenSize: CGFloat

    var body: some View {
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
class AuraAudioPlayer: ObservableObject {
    @Published var isPlaying = false
    @Published var currentTime = 0

    private var audioPlayer: AVAudioPlayer?
    private var timer: Timer?

    func play(url: URL) {
        if let player = audioPlayer, !isPlaying {
            player.play()
            isPlaying = true
            startTimer()
            return
        }

        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playback, mode: .default)
            try audioSession.setActive(true)

            audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer?.prepareToPlay()

            if currentTime > 0 {
                audioPlayer?.currentTime = TimeInterval(currentTime)
            }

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

        do {
            try AVAudioSession.sharedInstance().setActive(false)
        } catch {
            print("Failed to deactivate audio session: \(error)")
        }
    }

    func skip(seconds: Int) {
        guard let player = audioPlayer else { return }

        let newTime = max(0, min(player.duration, player.currentTime + Double(seconds)))
        player.currentTime = newTime
        currentTime = Int(newTime)
    }

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self, let player = self.audioPlayer else { return }

            self.currentTime = Int(player.currentTime)

            if !player.isPlaying && self.isPlaying {
                self.isPlaying = false
                self.currentTime = 0
                self.stopTimer()
            }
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
