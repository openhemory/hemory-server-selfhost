//
//  AudioPlayerService.swift
//  Hemory
//
//  音频播放服务 - 支持后台播放
//

import Foundation
import AVFoundation
import MediaPlayer
import os.log

@MainActor
class AudioPlayerService: NSObject, ObservableObject {
    static let shared = AudioPlayerService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "AudioPlayer")
    private var player: AVAudioPlayer?
    private var displayLink: CADisplayLink?
    
    @Published var isPlaying = false
    @Published var currentTime: TimeInterval = 0
    @Published var duration: TimeInterval = 0
    @Published var progress: Double = 0
    @Published var currentURL: URL?
    
    // 播放设置
    var rate: Float = 1.0 {
        didSet { player?.rate = rate }
    }
    
    override init() {
        super.init()
        setupAudioSession()
        setupRemoteCommands()
    }
    
    // MARK: - Setup
    
    private func setupAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [])
            try session.setActive(true)
        } catch {
            logger.error("Audio session setup failed: \(error.localizedDescription)")
        }
    }
    
    private func setupRemoteCommands() {
        let commandCenter = MPRemoteCommandCenter.shared()
        
        commandCenter.playCommand.addTarget { [weak self] _ in
            self?.play()
            return .success
        }
        
        commandCenter.pauseCommand.addTarget { [weak self] _ in
            self?.pause()
            return .success
        }
        
        commandCenter.skipForwardCommand.preferredIntervals = [15]
        commandCenter.skipForwardCommand.addTarget { [weak self] _ in
            self?.skip(seconds: 15)
            return .success
        }
        
        commandCenter.skipBackwardCommand.preferredIntervals = [15]
        commandCenter.skipBackwardCommand.addTarget { [weak self] _ in
            self?.skip(seconds: -15)
            return .success
        }
        
        commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(to: event.positionTime)
            return .success
        }
    }
    
    // MARK: - Playback Control
    
    func load(url: URL) throws {
        logger.info("Loading audio: \(url.lastPathComponent)")
        print("[AudioPlayerService] load() called for: \(url.lastPathComponent)")
        
        do {
            let session = AVAudioSession.sharedInstance()
            print("[AudioPlayerService] current category: \(session.category.rawValue), mode: \(session.mode.rawValue)")
            try session.setCategory(.playback, mode: .spokenAudio, options: [])
            try session.setActive(true)
            print("[AudioPlayerService] audio session set to .playback successfully")
        } catch {
            logger.error("Failed to set playback session: \(error.localizedDescription)")
            print("[AudioPlayerService] ERROR setting audio session: \(error)")
        }
        
        player = try AVAudioPlayer(contentsOf: url)
        player?.delegate = self
        player?.enableRate = true
        player?.prepareToPlay()
        
        currentURL = url
        duration = player?.duration ?? 0
        currentTime = 0
        progress = 0
        
        print("[AudioPlayerService] loaded OK, duration=\(duration)")
        updateNowPlayingInfo()
    }
    
    func play() {
        guard let player = player else {
            print("[AudioPlayerService] play() called but player is nil")
            return
        }
        player.rate = rate
        let success = player.play()
        isPlaying = success
        print("[AudioPlayerService] play() result=\(success), isPlaying=\(isPlaying)")
        if success {
            startProgressTimer()
        }
        updateNowPlayingInfo()
        logger.info("Playback started: \(success)")
    }
    
    func pause() {
        player?.pause()
        isPlaying = false
        stopProgressTimer()
        updateNowPlayingInfo()
        logger.info("Playback paused")
    }
    
    func stop() {
        player?.stop()
        player?.currentTime = 0
        isPlaying = false
        currentTime = 0
        progress = 0
        stopProgressTimer()
        logger.info("Playback stopped")
    }
    
    func seek(to time: TimeInterval) {
        player?.currentTime = max(0, min(time, duration))
        currentTime = player?.currentTime ?? 0
        progress = duration > 0 ? currentTime / duration : 0
        updateNowPlayingInfo()
    }
    
    func skip(seconds: TimeInterval) {
        let newTime = currentTime + seconds
        seek(to: newTime)
    }
    
    func setRate(_ newRate: Float) {
        rate = max(0.5, min(2.0, newRate))
    }
    
    // MARK: - Progress Timer
    
    private func startProgressTimer() {
        displayLink = CADisplayLink(target: self, selector: #selector(updateProgress))
        displayLink?.add(to: .main, forMode: .common)
    }
    
    private func stopProgressTimer() {
        displayLink?.invalidate()
        displayLink = nil
    }
    
    @objc private func updateProgress() {
        guard let player = player else { return }
        currentTime = player.currentTime
        progress = duration > 0 ? currentTime / duration : 0
    }
    
    // MARK: - Now Playing Info
    
    private func updateNowPlayingInfo() {
        var info = [String: Any]()
        info[MPMediaItemPropertyTitle] = currentURL?.deletingPathExtension().lastPathComponent ?? "Hemory"
        info[MPMediaItemPropertyPlaybackDuration] = duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? rate : 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

// MARK: - AVAudioPlayerDelegate

extension AudioPlayerService: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            isPlaying = false
            currentTime = 0
            progress = 0
            stopProgressTimer()
            logger.info("Playback finished")
        }
    }
    
    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor in
            logger.error("Decode error: \(error?.localizedDescription ?? "Unknown")")
            isPlaying = false
        }
    }
}
