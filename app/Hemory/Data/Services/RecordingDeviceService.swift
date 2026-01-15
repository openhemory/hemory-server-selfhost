//
//  RecordingDeviceService.swift
//  Hemory
//
//  录音卡设备服务 - 管理蓝牙录音设备的连接、文件同步和播放
//

import Foundation
import AVFoundation
import os.log

actor RecordingDeviceService {
    static let shared = RecordingDeviceService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "RecordingDevice")
    
    private var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var opusProcessor: OpusProcessorWrapper?
    private var isPlaying = false
    private var playbackTask: Task<Void, Never>?
    
    // MARK: - Device Connection
    
    func scanForDevices() async {
        logger.info("Scanning for recording devices...")
        await BluetoothManager.shared.startScanning()
    }
    
    func connectToDevice(_ device: BluetoothDevice) async throws {
        logger.info("Connecting to recording device: \(device.name)")
        try await BluetoothManager.shared.connect(to: device)
    }
    
    func disconnectDevice() async {
        logger.info("Disconnecting recording device")
        await BluetoothManager.shared.disconnect()
    }
    
    // MARK: - File Sync
    
    func syncFiles(from device: BluetoothDevice) async throws -> [URL] {
        logger.info("Syncing files from device: \(device.name)")
        
        let asrFiles = try await fetchASRFileList(from: device)
        var convertedFiles: [URL] = []
        
        for asrFile in asrFiles {
            let wavURL = try await convertASRToWAV(asrFile)
            convertedFiles.append(wavURL)
        }
        
        logger.info("Synced \(convertedFiles.count) files")
        return convertedFiles
    }
    
    private func fetchASRFileList(from device: BluetoothDevice) async throws -> [URL] {
        // TODO: Implement BLE file transfer protocol
        return []
    }
    
    // MARK: - ASR to WAV Conversion
    
    func convertASRToWAV(_ asrURL: URL) async throws -> URL {
        logger.info("Converting ASR file: \(asrURL.lastPathComponent)")
        
        let documentsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let outputDir = documentsDir.appendingPathComponent("Hemory/converted")
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        
        let outputName = asrURL.deletingPathExtension().lastPathComponent + ".wav"
        let outputURL = outputDir.appendingPathComponent(outputName)
        
        let processor = OpusProcessorWrapper()
        _ = try processor.processToWAV(
            inputPath: asrURL.path,
            outputPath: outputURL.path
        ) { progress in
            self.logger.debug("Conversion progress: \(progress * 100)%")
        }
        
        logger.info("Converted to: \(outputURL.lastPathComponent)")
        return outputURL
    }
    
    // MARK: - Streaming Playback
    
    func playASRFile(_ url: URL) async throws {
        logger.info("Starting streaming playback: \(url.lastPathComponent)")
        
        stopPlayback()
        
        try configureAudioSession()
        try setupAudioEngine()
        
        opusProcessor = OpusProcessorWrapper()
        try opusProcessor?.create()
        try opusProcessor?.openFile(path: url.path)
        try opusProcessor?.startProcessing()
        
        isPlaying = true
        
        playbackTask = Task {
            await streamAudioPlayback()
        }
    }
    
    private func configureAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
    }
    
    private func setupAudioEngine() throws {
        audioEngine = AVAudioEngine()
        playerNode = AVAudioPlayerNode()
        
        guard let engine = audioEngine, let player = playerNode else {
            throw RecordingDeviceError.audioEngineSetupFailed
        }
        
        engine.attach(player)
        
        let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: OpusProcessorWrapper.outputSampleRate,
            channels: AVAudioChannelCount(OpusProcessorWrapper.outputChannels),
            interleaved: false
        )!
        
        engine.connect(player, to: engine.mainMixerNode, format: format)
        try engine.start()
        player.play()
    }
    
    private func streamAudioPlayback() async {
        guard let processor = opusProcessor, let player = playerNode else { return }
        
        let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: OpusProcessorWrapper.outputSampleRate,
            channels: AVAudioChannelCount(OpusProcessorWrapper.outputChannels),
            interleaved: false
        )!
        
        while isPlaying {
            do {
                guard let pcmData = try processor.processNextChunk() else {
                    print("[RecordingDevice] Playback complete")
                    break
                }
                
                let floatBuffer = convertPCMToFloat(pcmData)
                
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(floatBuffer.count)) else {
                    continue
                }
                
                buffer.frameLength = buffer.frameCapacity
                let channelData = buffer.floatChannelData![0]
                for (index, sample) in floatBuffer.enumerated() {
                    channelData[index] = sample
                }
                
                await player.scheduleBuffer(buffer)
                
            } catch OpusProcessorWrapper.OpusProcessorError.noData {
                try? await Task.sleep(for: .milliseconds(10))
                continue
            } catch {
                print("[RecordingDevice] Playback error: \(error)")
                break
            }
        }
        
        isPlaying = false
    }
    
    private func convertPCMToFloat(_ pcmData: Data) -> [Float] {
        let int16Count = pcmData.count / 2
        var floatSamples = [Float](repeating: 0, count: int16Count)
        
        pcmData.withUnsafeBytes { rawBuffer in
            let int16Buffer = rawBuffer.bindMemory(to: Int16.self)
            for i in 0..<int16Count {
                floatSamples[i] = Float(int16Buffer[i]) / Float(Int16.max)
            }
        }
        
        return floatSamples
    }
    
    func pausePlayback() {
        playerNode?.pause()
        try? opusProcessor?.pauseProcessing()
        logger.info("Playback paused")
    }
    
    func resumePlayback() {
        playerNode?.play()
        try? opusProcessor?.resumeProcessing()
        logger.info("Playback resumed")
    }
    
    func stopPlayback() {
        isPlaying = false
        playbackTask?.cancel()
        playbackTask = nil
        
        playerNode?.stop()
        audioEngine?.stop()
        opusProcessor?.destroy()
        opusProcessor = nil
        
        logger.info("Playback stopped")
    }
    
    func getPlaybackProgress() -> Float {
        return opusProcessor?.getProgress() ?? 0
    }
}

// MARK: - Errors

enum RecordingDeviceError: Error, LocalizedError {
    case deviceNotConnected
    case fileTransferFailed
    case conversionFailed
    case audioEngineSetupFailed
    case playbackFailed
    
    var errorDescription: String? {
        switch self {
        case .deviceNotConnected: return "Recording device not connected"
        case .fileTransferFailed: return "File transfer failed"
        case .conversionFailed: return "ASR to WAV conversion failed"
        case .audioEngineSetupFailed: return "Audio engine setup failed"
        case .playbackFailed: return "Playback failed"
        }
    }
}
