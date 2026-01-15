//
//  OpusProcessorWrapper.swift
//  Hemory
//
//  Swift wrapper for opus_processor SDK
//  Provides Opus audio decoding and streaming playback
//

import Foundation
import AVFoundation

final class OpusProcessorWrapper {

    // MARK: - Types

    enum OpusProcessorError: Error, LocalizedError {
        case createFailed
        case openFileFailed(Int32)
        case processingFailed(Int32)
        case invalidState
        case bufferTooSmall
        case endOfFile
        case noData
        case fileWriteFailed

        var errorDescription: String? {
            switch self {
            case .createFailed:
                return "Failed to create opus processor context"
            case .openFileFailed(let code):
                return "Failed to open file: error code \(code)"
            case .processingFailed(let code):
                return "Processing failed: error code \(code)"
            case .invalidState:
                return "Invalid processor state"
            case .bufferTooSmall:
                return "Output buffer too small"
            case .endOfFile:
                return "End of file reached"
            case .noData:
                return "No data available"
            case .fileWriteFailed:
                return "Failed to write output file"
            }
        }
    }

    struct ProcessorConfig {
        var sampleRate: Int32 = 16000
        var channels: Int32 = 2
        var bitsPerSample: Int32 = 16

        func toCConfig() -> OpusProcessorConfig {
            return OpusProcessorConfig(
                sample_rate: sampleRate,
                channels: channels,
                bits_per_sample: bitsPerSample
            )
        }
    }

    // MARK: - Properties

    private var context: UnsafeMutableRawPointer?
    private var config: ProcessorConfig

    static let outputSampleRate: Double = 16000
    static let outputChannels: Int = 1
    static let bytesPerChunk: Int = 3200  // 100ms of 16kHz mono PCM (Int16)

    // MARK: - Initialization

    init(config: ProcessorConfig = ProcessorConfig()) {
        self.config = config
    }

    deinit {
        destroy()
    }

    // MARK: - Public Methods

    static func version() -> String {
        if let version = opus_processor_get_version() {
            return String(cString: version)
        }
        return "Unknown"
    }

    func create() throws {
        var cConfig = config.toCConfig()
        context = opus_processor_create(&cConfig)
        guard context != nil else {
            throw OpusProcessorError.createFailed
        }
    }

    func openFile(path: String) throws {
        guard let ctx = context else {
            throw OpusProcessorError.invalidState
        }
        let result = opus_processor_open_file(ctx, path)
        guard result == OPUS_PROCESSOR_SUCCESS.rawValue else {
            throw OpusProcessorError.openFileFailed(result)
        }
    }

    func startProcessing() throws {
        guard let ctx = context else {
            throw OpusProcessorError.invalidState
        }
        let result = opus_processor_start(ctx)
        guard result == OPUS_PROCESSOR_SUCCESS.rawValue else {
            throw OpusProcessorError.processingFailed(result)
        }
    }

    func pauseProcessing() throws {
        guard let ctx = context else {
            throw OpusProcessorError.invalidState
        }
        let result = opus_processor_pause(ctx)
        guard result == OPUS_PROCESSOR_SUCCESS.rawValue else {
            throw OpusProcessorError.processingFailed(result)
        }
    }

    func resumeProcessing() throws {
        guard let ctx = context else {
            throw OpusProcessorError.invalidState
        }
        let result = opus_processor_resume(ctx)
        guard result == OPUS_PROCESSOR_SUCCESS.rawValue else {
            throw OpusProcessorError.processingFailed(result)
        }
    }

    func stopProcessing() throws {
        guard let ctx = context else {
            throw OpusProcessorError.invalidState
        }
        let result = opus_processor_stop(ctx)
        guard result == OPUS_PROCESSOR_SUCCESS.rawValue else {
            throw OpusProcessorError.processingFailed(result)
        }
    }

    func getProgress() -> Float {
        guard let ctx = context else { return 0 }
        return opus_processor_get_progress(ctx)
    }

    func processNextChunk() throws -> Data? {
        guard let ctx = context else {
            throw OpusProcessorError.invalidState
        }

        var buffer = [UInt8](repeating: 0, count: Self.bytesPerChunk)
        var dataSize: Int32 = 0

        let result = opus_processor_process_next_chunk(
            ctx,
            &buffer,
            Int32(buffer.count),
            &dataSize
        )

        if result == OPUS_PROCESSOR_ERROR_END_OF_FILE.rawValue {
            return nil
        }

        if result == OPUS_PROCESSOR_ERROR_NO_DATA.rawValue {
            throw OpusProcessorError.noData
        }

        guard result == OPUS_PROCESSOR_SUCCESS.rawValue else {
            throw OpusProcessorError.processingFailed(result)
        }

        return Data(bytes: buffer, count: Int(dataSize))
    }

    func destroy() {
        if let ctx = context {
            opus_processor_destroy_polling(ctx)
            context = nil
        }
    }

    // MARK: - High-level Conversion Methods

    func processToWAV(
        inputPath: String,
        outputPath: String,
        progressCallback: ((Double) -> Void)? = nil
    ) throws -> Double {
        if context == nil {
            try create()
        }

        try openFile(path: inputPath)
        progressCallback?(0.05)

        try startProcessing()
        progressCallback?(0.10)

        var allPCMData = Data()

        while true {
            do {
                guard let chunkData = try processNextChunk() else {
                    break
                }
                allPCMData.append(chunkData)
                let progress = Double(getProgress())
                progressCallback?(0.10 + progress * 0.80)
            } catch OpusProcessorError.noData {
                usleep(1000)
                continue
            }
        }

        progressCallback?(0.90)

        let totalSamples = allPCMData.count / 2
        let duration = Double(totalSamples) / Self.outputSampleRate

        try writeWAVFile(pcmData: allPCMData, to: outputPath)
        progressCallback?(1.0)

        return duration
    }

    private func writeWAVFile(pcmData: Data, to path: String) throws {
        let sampleRate: Int32 = 16000
        let channels: Int16 = 1
        let bitsPerSample: Int16 = 16
        let bytesPerSample: Int16 = bitsPerSample / 8
        let blockAlign: Int16 = channels * bytesPerSample
        let byteRate: Int32 = sampleRate * Int32(blockAlign)

        let dataSize: Int32 = Int32(pcmData.count)
        let fileSize: Int32 = 36 + dataSize

        var wavData = Data()

        wavData.append(contentsOf: "RIFF".utf8)
        wavData.append(contentsOf: withUnsafeBytes(of: fileSize.littleEndian) { Data($0) })
        wavData.append(contentsOf: "WAVE".utf8)

        wavData.append(contentsOf: "fmt ".utf8)
        wavData.append(contentsOf: withUnsafeBytes(of: Int32(16).littleEndian) { Data($0) })
        wavData.append(contentsOf: withUnsafeBytes(of: Int16(1).littleEndian) { Data($0) })
        wavData.append(contentsOf: withUnsafeBytes(of: channels.littleEndian) { Data($0) })
        wavData.append(contentsOf: withUnsafeBytes(of: sampleRate.littleEndian) { Data($0) })
        wavData.append(contentsOf: withUnsafeBytes(of: byteRate.littleEndian) { Data($0) })
        wavData.append(contentsOf: withUnsafeBytes(of: blockAlign.littleEndian) { Data($0) })
        wavData.append(contentsOf: withUnsafeBytes(of: bitsPerSample.littleEndian) { Data($0) })

        wavData.append(contentsOf: "data".utf8)
        wavData.append(contentsOf: withUnsafeBytes(of: dataSize.littleEndian) { Data($0) })
        wavData.append(pcmData)

        let url = URL(fileURLWithPath: path)
        try wavData.write(to: url)
    }
}
