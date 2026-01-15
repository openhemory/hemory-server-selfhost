//
//  TTSService.swift
//  Hemory
//
//  文本转语音服务
//

import Foundation
import AVFoundation
import os.log

actor TTSService: NSObject {
    static let shared = TTSService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "TTS")
    private let synthesizer = AVSpeechSynthesizer()
    
    private var speakingContinuation: CheckedContinuation<Void, Error>?
    private var currentUtterance: AVSpeechUtterance?
    
    @Published private(set) var isSpeaking = false
    @Published private(set) var currentProgress: Double = 0
    
    // 配置
    var rate: Float = AVSpeechUtteranceDefaultSpeechRate
    var pitch: Float = 1.0
    var volume: Float = 1.0
    var voiceIdentifier: String?
    
    override init() {
        super.init()
        Task { await setupDelegate() }
    }
    
    private func setupDelegate() {
        synthesizer.delegate = self
    }
    
    // MARK: - Public API
    
    func speak(_ text: String, language: String = "zh-CN") async throws {
        await Task.yield()  // Ensure async context
        logger.info("Speaking text: \(text.prefix(50))...")
        
        configureAudioSession()
        
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = rate
        utterance.pitchMultiplier = pitch
        utterance.volume = volume
        
        if let voiceId = voiceIdentifier {
            utterance.voice = AVSpeechSynthesisVoice(identifier: voiceId)
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: language)
        }
        
        currentUtterance = utterance
        isSpeaking = true
        currentProgress = 0
        
        return try await withCheckedThrowingContinuation { continuation in
            self.speakingContinuation = continuation
            self.synthesizer.speak(utterance)
        }
    }
    
    func speakSegments(_ segments: [String], language: String = "zh-CN", 
                       onSegmentComplete: ((Int) -> Void)? = nil) async throws {
        for (index, segment) in segments.enumerated() {
            try await speak(segment, language: language)
            onSegmentComplete?(index)
        }
    }
    
    func pause() {
        guard isSpeaking else { return }
        synthesizer.pauseSpeaking(at: .word)
        logger.info("TTS paused")
    }
    
    func resume() {
        synthesizer.continueSpeaking()
        logger.info("TTS resumed")
    }
    
    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        isSpeaking = false
        currentProgress = 0
        speakingContinuation?.resume()
        speakingContinuation = nil
        logger.info("TTS stopped")
    }
    
    // MARK: - Voice Management
    
    func availableVoices(for language: String? = nil) -> [AVSpeechSynthesisVoice] {
        if let lang = language {
            return AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(lang.prefix(2).lowercased()) }
        }
        return AVSpeechSynthesisVoice.speechVoices()
    }
    
    func setVoice(_ voice: AVSpeechSynthesisVoice) {
        voiceIdentifier = voice.identifier
    }
    
    func setRate(_ newRate: Float) {
        rate = max(AVSpeechUtteranceMinimumSpeechRate, 
                   min(AVSpeechUtteranceMaximumSpeechRate, newRate))
    }
    
    // MARK: - Private
    
    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try session.setActive(true)
        } catch {
            logger.error("Failed to configure audio session: \(error)")
        }
    }
}

// MARK: - AVSpeechSynthesizerDelegate

extension TTSService: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, 
                                       didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            await MainActor.run {
                Task {
                    await self.handleDidFinish()
                }
            }
        }
    }
    
    private func handleDidFinish() {
        isSpeaking = false
        currentProgress = 1.0
        speakingContinuation?.resume()
        speakingContinuation = nil
        logger.info("TTS finished")
    }
    
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, 
                                       didCancel utterance: AVSpeechUtterance) {
        Task {
            await self.handleDidCancel()
        }
    }
    
    private func handleDidCancel() {
        isSpeaking = false
        speakingContinuation?.resume(throwing: TTSError.cancelled)
        speakingContinuation = nil
    }
    
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       willSpeakRangeOfSpeechString characterRange: NSRange,
                                       utterance: AVSpeechUtterance) {
        Task {
            await self.updateProgress(characterRange: characterRange, totalLength: utterance.speechString.count)
        }
    }
    
    private func updateProgress(characterRange: NSRange, totalLength: Int) {
        currentProgress = Double(characterRange.location + characterRange.length) / Double(totalLength)
    }
}

enum TTSError: Error {
    case cancelled
    case audioSessionFailed
}
