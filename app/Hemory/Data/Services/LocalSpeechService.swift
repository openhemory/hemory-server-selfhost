//
//  LocalSpeechService.swift
//  Hemory
//
//  本地语音识别服务 - 使用 iOS Speech Framework
//

import Foundation
import Speech
import AVFoundation
import os.log

actor LocalSpeechService {
    static let shared = LocalSpeechService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "LocalSpeech")
    private var recognizer: SFSpeechRecognizer?
    private var recognitionTask: SFSpeechRecognitionTask?
    
    @Published private(set) var isRecognizing = false
    @Published private(set) var authorizationStatus: SFSpeechRecognizerAuthorizationStatus = .notDetermined
    
    private init() {
        recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    }
    
    // MARK: - Authorization
    
    func requestAuthorization() async -> Bool {
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                Task {
                    self.authorizationStatus = status
                    continuation.resume(returning: status == .authorized)
                }
            }
        }
    }
    
    private func setAuthStatus(_ status: SFSpeechRecognizerAuthorizationStatus) {
        authorizationStatus = status
    }
    
    // MARK: - Recognition
    
    func recognizeAudio(at url: URL, language: String = "zh-CN") async throws -> TranscriptionResult {
        logger.info("Starting local recognition: \(url.lastPathComponent)")
        
        if authorizationStatus != .authorized {
            let authorized = await requestAuthorization()
            if !authorized {
                throw LocalSpeechError.notAuthorized
            }
        }
        
        if recognizer?.locale.identifier != language {
            recognizer = SFSpeechRecognizer(locale: Locale(identifier: language))
        }
        
        guard let recognizer = recognizer, recognizer.isAvailable else {
            throw LocalSpeechError.recognizerNotAvailable
        }
        
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        
        if #available(iOS 16, *) {
            request.requiresOnDeviceRecognition = true
        }
        
        isRecognizing = true
        defer { isRecognizing = false }
        
        return try await withCheckedThrowingContinuation { continuation in
            recognitionTask = recognizer.recognitionTask(with: request) { result, error in
                if let error = error {
                    continuation.resume(throwing: error)
                    return
                }
                
                guard let result = result, result.isFinal else { return }
                
                let segments = result.bestTranscription.segments.map { segment in
                    TranscriptionSegment(
                        text: segment.substring,
                        startTime: segment.timestamp,
                        duration: segment.duration,
                        confidence: Double(segment.confidence)
                    )
                }
                
                let transcription = TranscriptionResult(
                    text: result.bestTranscription.formattedString,
                    segments: segments,
                    language: language
                )
                
                continuation.resume(returning: transcription)
            }
        }
    }
    
    func recognizeAudioStream(from audioEngine: AVAudioEngine, language: String = "zh-CN") -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            Task {
                guard let recognizer = self.recognizer, recognizer.isAvailable else {
                    continuation.finish(throwing: LocalSpeechError.recognizerNotAvailable)
                    return
                }
                
                let request = SFSpeechAudioBufferRecognitionRequest()
                request.shouldReportPartialResults = true
                
                let inputNode = audioEngine.inputNode
                let format = inputNode.outputFormat(forBus: 0)
                
                inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                    request.append(buffer)
                }
                
                do {
                    try audioEngine.start()
                } catch {
                    continuation.finish(throwing: error)
                    return
                }
                
                self.recognitionTask = recognizer.recognitionTask(with: request) { result, error in
                    if let error = error {
                        continuation.finish(throwing: error)
                        return
                    }
                    
                    if let result = result {
                        continuation.yield(result.bestTranscription.formattedString)
                        if result.isFinal {
                            continuation.finish()
                        }
                    }
                }
            }
        }
    }
    
    func stopRecognition() {
        recognitionTask?.cancel()
        recognitionTask = nil
        isRecognizing = false
    }
    
    // MARK: - Utilities
    
    func supportedLanguages() -> [String] {
        return SFSpeechRecognizer.supportedLocales().map { $0.identifier }
    }
    
    func isLanguageSupported(_ language: String) -> Bool {
        return SFSpeechRecognizer(locale: Locale(identifier: language))?.isAvailable ?? false
    }
}

// MARK: - Models

struct TranscriptionResult {
    let text: String
    let segments: [TranscriptionSegment]
    let language: String
}

struct TranscriptionSegment {
    let text: String
    let startTime: TimeInterval
    let duration: TimeInterval
    let confidence: Double
}

enum LocalSpeechError: LocalizedError {
    case notAuthorized
    case recognizerNotAvailable
    case recognitionFailed
    
    var errorDescription: String? {
        switch self {
        case .notAuthorized: return "语音识别未授权"
        case .recognizerNotAvailable: return "语音识别器不可用"
        case .recognitionFailed: return "识别失败"
        }
    }
}
