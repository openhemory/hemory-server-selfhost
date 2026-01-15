//
//  WeSpeakerService.swift
//  Hemory
//
//  WeSpeaker 声纹嵌入提取服务 (CoreML)
//

import Foundation
import CoreML
import AVFoundation
import Accelerate
import os.log

actor WeSpeakerService {
    static let shared = WeSpeakerService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "WeSpeaker")
    private var model: MLModel?
    
    private let sampleRate: Int = 16000
    private let embeddingDim: Int = 256
    private let windowSize: Int = 3 * 16000  // 3 seconds
    private let hopSize: Int = 16000         // 1 second hop
    
    private init() {}
    
    // MARK: - Model Loading
    
    func loadModel() async throws {
        logger.info("Loading WeSpeaker CoreML model")
        
        guard let modelURL = Bundle.main.url(forResource: "wespeaker", withExtension: "mlmodelc") else {
            throw WeSpeakerError.modelNotFound
        }
        
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        
        model = try MLModel(contentsOf: modelURL, configuration: config)
        logger.info("WeSpeaker model loaded successfully")
    }
    
    // MARK: - Embedding Extraction
    
    func extractEmbedding(from audioURL: URL) async throws -> [Float] {
        logger.info("Extracting embedding from: \(audioURL.lastPathComponent)")
        
        if model == nil {
            try await loadModel()
        }
        
        guard model != nil else {
            throw WeSpeakerError.modelNotLoaded
        }
        
        // 加载音频
        let audioData = try await loadAudio(from: audioURL)
        
        // 提取嵌入
        let embedding = try await processAudio(audioData)
        
        logger.info("Embedding extracted: \(embedding.count) dimensions")
        return embedding
    }
    
    func extractEmbeddings(from audioURL: URL, segmentDuration: Double = 3.0) async throws -> [[Float]] {
        logger.info("Extracting multiple embeddings from: \(audioURL.lastPathComponent)")
        
        if model == nil {
            try await loadModel()
        }
        
        guard model != nil else {
            throw WeSpeakerError.modelNotLoaded
        }
        
        let audioData = try await loadAudio(from: audioURL)
        var embeddings: [[Float]] = []
        
        let segmentSamples = Int(segmentDuration * Double(sampleRate))
        var offset = 0
        
        while offset + segmentSamples <= audioData.count {
            let segment = Array(audioData[offset..<(offset + segmentSamples)])
            let embedding = try await processAudio(segment)
            embeddings.append(embedding)
            offset += segmentSamples / 2  // 50% overlap
        }
        
        logger.info("Extracted \(embeddings.count) embeddings")
        return embeddings
    }
    
    // MARK: - Private Methods
    
    private func loadAudio(from url: URL) async throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let format = AVAudioFormat(standardFormatWithSampleRate: Double(sampleRate), channels: 1)!
        
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw WeSpeakerError.audioLoadFailed
        }
        
        try file.read(into: buffer)
        
        guard let floatData = buffer.floatChannelData?[0] else {
            throw WeSpeakerError.audioLoadFailed
        }
        
        return Array(UnsafeBufferPointer(start: floatData, count: Int(buffer.frameLength)))
    }
    
    private func processAudio(_ samples: [Float]) async throws -> [Float] {
        guard let model = model else {
            throw WeSpeakerError.modelNotLoaded
        }
        
        // 提取 Fbank 特征
        let fbank = extractFbank(from: samples)
        
        // 创建 MLMultiArray 输入
        let inputArray = try MLMultiArray(shape: [1, NSNumber(value: fbank.count / 80), 80], dataType: .float32)
        for (i, value) in fbank.enumerated() {
            inputArray[i] = NSNumber(value: value)
        }
        
        // 推理
        let input = try MLDictionaryFeatureProvider(dictionary: ["input": inputArray])
        let output = try await model.prediction(from: input)
        
        // 提取嵌入向量
        guard let embeddingArray = output.featureValue(for: "output")?.multiArrayValue else {
            throw WeSpeakerError.inferenceError
        }
        
        var embedding = [Float](repeating: 0, count: embeddingDim)
        for i in 0..<embeddingDim {
            embedding[i] = embeddingArray[i].floatValue
        }
        
        // L2 归一化
        return l2Normalize(embedding)
    }
    
    private func extractFbank(from samples: [Float]) -> [Float] {
        // 简化的 Fbank 特征提取
        let frameLength = 400  // 25ms at 16kHz
        let frameShift = 160   // 10ms
        let numMelBins = 80
        
        var frames: [[Float]] = []
        var offset = 0
        
        while offset + frameLength <= samples.count {
            let frame = Array(samples[offset..<(offset + frameLength)])
            frames.append(frame)
            offset += frameShift
        }
        
        // 对每帧应用汉明窗和 FFT，然后计算 Mel 滤波器组
        var fbank: [Float] = []
        for frame in frames {
            let windowed = applyHammingWindow(frame)
            let spectrum = computeFFT(windowed)
            let melEnergies = applyMelFilterbank(spectrum, numBins: numMelBins)
            fbank.append(contentsOf: melEnergies)
        }
        
        return fbank
    }
    
    private func applyHammingWindow(_ frame: [Float]) -> [Float] {
        let n = frame.count
        return frame.enumerated().map { i, x in
            x * (0.54 - 0.46 * cos(2 * .pi * Float(i) / Float(n - 1)))
        }
    }
    
    private func computeFFT(_ frame: [Float]) -> [Float] {
        let n = frame.count
        var real = frame
        var imag = [Float](repeating: 0, count: n)
        
        real.withUnsafeMutableBufferPointer { realPtr in
            imag.withUnsafeMutableBufferPointer { imagPtr in
                var splitComplex = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)
                let log2n = vDSP_Length(log2(Float(n)))
                guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return }
                vDSP_fft_zip(fftSetup, &splitComplex, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_destroy_fftsetup(fftSetup)
            }
        }
        
        // 计算幅度谱
        var magnitude = [Float](repeating: 0, count: n / 2)
        for i in 0..<(n / 2) {
            magnitude[i] = sqrt(real[i] * real[i] + imag[i] * imag[i])
        }
        return magnitude
    }
    
    private func applyMelFilterbank(_ spectrum: [Float], numBins: Int) -> [Float] {
        // 简化的 Mel 滤波器组
        let numFFT = spectrum.count
        var melEnergies = [Float](repeating: 0, count: numBins)
        
        for i in 0..<numBins {
            let start = i * numFFT / numBins
            let end = (i + 1) * numFFT / numBins
            var sum: Float = 0
            for j in start..<end {
                sum += spectrum[j] * spectrum[j]
            }
            melEnergies[i] = log(max(sum, 1e-10))
        }
        return melEnergies
    }
    
    private func l2Normalize(_ vector: [Float]) -> [Float] {
        var norm: Float = 0
        vDSP_svesq(vector, 1, &norm, vDSP_Length(vector.count))
        norm = sqrt(norm)
        
        if norm > 0 {
            var result = [Float](repeating: 0, count: vector.count)
            var divisor = norm
            vDSP_vsdiv(vector, 1, &divisor, &result, 1, vDSP_Length(vector.count))
            return result
        }
        return vector
    }
}

enum WeSpeakerError: Error {
    case modelNotFound
    case modelNotLoaded
    case audioLoadFailed
    case inferenceError
}
