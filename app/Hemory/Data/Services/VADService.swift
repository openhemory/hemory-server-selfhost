//
//  VADService.swift
//  Hemory
//
//  语音活动检测服务 - 基于能量和过零率的 VAD
//

import Foundation
import AVFoundation
import Accelerate
import os.log

actor VADService {
    static let shared = VADService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "VAD")
    
    // VAD 参数
    struct Config {
        var sampleRate: Int = 16000
        var frameDurationMs: Int = 30
        var paddingDurationMs: Int = 300
        var minSpeechDurationMs: Int = 250
        var maxSilenceDurationMs: Int = 1000
        var maxSegmentDuration: TimeInterval = 180 // 3分钟
        var energyThreshold: Float = 0.01
        var zeroCrossRateThreshold: Float = 0.1
    }
    
    var config = Config()
    
    private init() {}
    
    // MARK: - Public API
    
    func detectSpeechSegments(in audioURL: URL) async throws -> [SpeechSegment] {
        logger.info("Detecting speech segments in: \(audioURL.lastPathComponent)")
        
        let samples = try await loadAudio(from: audioURL)
        let frameSize = config.sampleRate * config.frameDurationMs / 1000
        let frames = splitIntoFrames(samples, frameSize: frameSize)
        
        var segments: [SpeechSegment] = []
        var currentSegmentStart: Int?
        var silenceFrameCount = 0
        let maxSilenceFrames = config.maxSilenceDurationMs / config.frameDurationMs
        
        for (index, frame) in frames.enumerated() {
            let isSpeech = detectSpeech(in: frame)
            
            if isSpeech {
                if currentSegmentStart == nil {
                    currentSegmentStart = index
                }
                silenceFrameCount = 0
            } else {
                if currentSegmentStart != nil {
                    silenceFrameCount += 1
                    if silenceFrameCount >= maxSilenceFrames {
                        let startTime = TimeInterval(currentSegmentStart!) * TimeInterval(config.frameDurationMs) / 1000.0
                        let endTime = TimeInterval(index - silenceFrameCount) * TimeInterval(config.frameDurationMs) / 1000.0
                        
                        if endTime - startTime >= TimeInterval(config.minSpeechDurationMs) / 1000.0 {
                            segments.append(SpeechSegment(startTime: startTime, endTime: endTime))
                        }
                        currentSegmentStart = nil
                        silenceFrameCount = 0
                    }
                }
            }
        }
        
        // 处理最后一个片段
        if let start = currentSegmentStart {
            let startTime = TimeInterval(start) * TimeInterval(config.frameDurationMs) / 1000.0
            let endTime = TimeInterval(frames.count) * TimeInterval(config.frameDurationMs) / 1000.0
            segments.append(SpeechSegment(startTime: startTime, endTime: endTime))
        }
        
        logger.info("Detected \(segments.count) speech segments")
        return mergeAndSplitSegments(segments)
    }
    
    func splitAudio(at url: URL, segments: [SpeechSegment]) async throws -> [URL] {
        logger.info("Splitting audio into \(segments.count) segments")
        
        var outputURLs: [URL] = []
        let tempDir = FileManager.default.temporaryDirectory
        
        for (index, segment) in segments.enumerated() {
            let outputURL = tempDir.appendingPathComponent("segment_\(index).m4a")
            try await extractSegment(from: url, to: outputURL, start: segment.startTime, end: segment.endTime)
            outputURLs.append(outputURL)
        }
        
        return outputURLs
    }
    
    // MARK: - Private Methods
    
    private func loadAudio(from url: URL) async throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let format = AVAudioFormat(standardFormatWithSampleRate: Double(config.sampleRate), channels: 1)!
        
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw VADError.audioLoadFailed
        }
        
        try file.read(into: buffer)
        
        guard let floatData = buffer.floatChannelData?[0] else {
            throw VADError.audioLoadFailed
        }
        
        return Array(UnsafeBufferPointer(start: floatData, count: Int(buffer.frameLength)))
    }
    
    private func splitIntoFrames(_ samples: [Float], frameSize: Int) -> [[Float]] {
        var frames: [[Float]] = []
        var offset = 0
        
        while offset + frameSize <= samples.count {
            frames.append(Array(samples[offset..<(offset + frameSize)]))
            offset += frameSize
        }
        
        return frames
    }
    
    private func detectSpeech(in frame: [Float]) -> Bool {
        let energy = calculateEnergy(frame)
        let zcr = calculateZeroCrossRate(frame)
        return energy > config.energyThreshold && zcr < config.zeroCrossRateThreshold
    }
    
    private func calculateEnergy(_ frame: [Float]) -> Float {
        var sum: Float = 0
        vDSP_svesq(frame, 1, &sum, vDSP_Length(frame.count))
        return sum / Float(frame.count)
    }
    
    private func calculateZeroCrossRate(_ frame: [Float]) -> Float {
        var crossings = 0
        for i in 1..<frame.count {
            if (frame[i] >= 0) != (frame[i-1] >= 0) {
                crossings += 1
            }
        }
        return Float(crossings) / Float(frame.count)
    }
    
    private func mergeAndSplitSegments(_ segments: [SpeechSegment]) -> [SpeechSegment] {
        guard !segments.isEmpty else { return [] }
        
        var result: [SpeechSegment] = []
        var current = segments[0]
        
        for segment in segments.dropFirst() {
            let gap = segment.startTime - current.endTime
            if gap < 0.5 { // 合并间隔小于0.5秒的片段
                current = SpeechSegment(startTime: current.startTime, endTime: segment.endTime)
            } else {
                result.append(contentsOf: splitIfTooLong(current))
                current = segment
            }
        }
        result.append(contentsOf: splitIfTooLong(current))
        
        return result
    }
    
    private func splitIfTooLong(_ segment: SpeechSegment) -> [SpeechSegment] {
        let duration = segment.endTime - segment.startTime
        if duration <= config.maxSegmentDuration {
            return [segment]
        }
        
        var result: [SpeechSegment] = []
        var start = segment.startTime
        while start < segment.endTime {
            let end = min(start + config.maxSegmentDuration, segment.endTime)
            result.append(SpeechSegment(startTime: start, endTime: end))
            start = end
        }
        return result
    }
    
    private func extractSegment(from inputURL: URL, to outputURL: URL, start: TimeInterval, end: TimeInterval) async throws {
        let asset = AVAsset(url: inputURL)
        guard let exportSession = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw VADError.exportFailed
        }
        
        exportSession.outputURL = outputURL
        exportSession.outputFileType = .m4a
        exportSession.timeRange = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 1000),
            end: CMTime(seconds: end, preferredTimescale: 1000)
        )
        
        await exportSession.export()
        
        if exportSession.status != .completed {
            throw VADError.exportFailed
        }
    }
}

struct SpeechSegment {
    let startTime: TimeInterval
    let endTime: TimeInterval
    var duration: TimeInterval { endTime - startTime }
}

enum VADError: Error {
    case audioLoadFailed
    case exportFailed
}
