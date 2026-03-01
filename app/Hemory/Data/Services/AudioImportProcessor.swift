//
//  AudioImportProcessor.swift
//  Hemory
//
//  音频导入处理服务 — ffmpeg 转码、30 分钟拆分、元数据 JSON 生成
//

import Foundation
import AVFoundation
import CoreMedia
#if canImport(ffmpegkit)
import ffmpegkit
#endif

enum AudioImportError: LocalizedError {
    case unsupportedFormat
    case diskSpaceFull
    case transcodeFailed(String)
    case splitFailed(String)
    case cancelled
    
    var errorDescription: String? {
        switch self {
        case .unsupportedFormat: return "不支持的文件格式"
        case .diskSpaceFull: return "磁盘空间不足"
        case .transcodeFailed(let msg): return "转码失败: \(msg)"
        case .splitFailed(let msg): return "拆分失败: \(msg)"
        case .cancelled: return "操作已取消"
        }
    }
}

enum ImportProgress: Sendable {
    case preparing(totalDuration: Double, estimatedSegments: Int)
    case transcoding(completedSegments: Int, totalSegments: Int, segmentProgress: Double)
    case generatingMetadata
    case log(String)
    case completed
    case failed(Error)
}

actor AudioImportProcessor {
    static let shared = AudioImportProcessor()
    
    private let fileManager = FileManager.default
    private let splitDuration: Int = 1800 // 30 minutes in seconds
    
    /// 多用户隔离的音频目录: Documents/Hemory/users/<user>/audio/iphone/
    var audioDirectory: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
        return docs.appendingPathComponent("Hemory/users/\(dirName)/audio/iphone", isDirectory: true)
    }
    
    /// 确保 audio 目录存在
    private func ensureAudioDirectory() throws {
        if !fileManager.fileExists(atPath: audioDirectory.path) {
            try fileManager.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
        }
    }
    
    /// 生成 baseName（基于开始时间，系统时区）
    private func generateBaseName(from startTime: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        formatter.timeZone = .current
        return formatter.string(from: startTime)
    }
    
    /// 处理文件名冲突
    private func resolveConflict(baseName: String) -> String {
        let mainFile = audioDirectory.appendingPathComponent("\(baseName).m4a")
        if !fileManager.fileExists(atPath: mainFile.path) {
            return baseName
        }
        var suffix = 2
        while true {
            let candidate = "\(baseName)_v\(suffix)"
            let candidateFile = audioDirectory.appendingPathComponent("\(candidate).m4a")
            if !fileManager.fileExists(atPath: candidateFile.path) {
                return candidate
            }
            suffix += 1
        }
    }
    
    /// 快速导入：复制原始文件到 audio 目录，创建 pending 元数据，立即返回
    func quickImport(sourceURL: URL, startTime: Date) throws -> ImportedSessionMetadata {
        print("[AudioImport] 快速导入: \(sourceURL.lastPathComponent)")
        
        try ensureAudioDirectory()
        
        let baseName = resolveConflict(baseName: generateBaseName(from: startTime))
        let originalExt = sourceURL.pathExtension.lowercased()
        let originalFileName = "\(baseName)_original.\(originalExt)"
        let destURL = audioDirectory.appendingPathComponent(originalFileName)
        
        print("[AudioImport] 复制原始文件 -> \(destURL.path)")
        if fileManager.fileExists(atPath: destURL.path) {
            try fileManager.removeItem(at: destURL)
        }
        try fileManager.copyItem(at: sourceURL, to: destURL)
        
        let attrs = try fileManager.attributesOfItem(atPath: destURL.path)
        let fileSize = attrs[.size] as? Int64 ?? 0
        
        let segment = ImportedSegmentMetadata(
            segmentIndex: 0,
            fileName: originalFileName,
            createdAt: startTime,
            duration: nil,
            fileSize: fileSize,
            status: "pending"
        )
        
        let metadata = ImportedSessionMetadata(
            sessionId: baseName,
            sessionStartTime: startTime,
            segments: [segment],
            processingStatus: "pending",
            originalFileName: sourceURL.lastPathComponent
        )
        
        let jsonURL = audioDirectory.appendingPathComponent("\(baseName).json")
        let jsonData = try ImportedSessionMetadata.jsonEncoder.encode(metadata)
        try jsonData.write(to: jsonURL)
        
        print("[AudioImport] 快速导入完成: \(baseName), JSON 已写入")
        return metadata
    }
    
    /// 后台转码：读取 pending 元数据，转码+拆分，更新为 completed
    func processTranscode(sessionId: String, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        print("[AudioImport] 后台转码开始: \(sessionId)")
        
        let jsonURL = audioDirectory.appendingPathComponent("\(sessionId).json")
        let jsonData = try Data(contentsOf: jsonURL)
        var metadata = try ImportedSessionMetadata.jsonDecoder.decode(ImportedSessionMetadata.self, from: jsonData)
        
        guard metadata.processingStatus == "pending" || metadata.processingStatus == "processing" else {
            print("[AudioImport] 跳过: status=\(metadata.processingStatus ?? "nil")")
            return
        }
        
        // 标记为 processing
        metadata.processingStatus = "processing"
        try ImportedSessionMetadata.jsonEncoder.encode(metadata).write(to: jsonURL)
        onProgress(0.1)
        
        // 找到原始文件
        guard let originalSegment = metadata.segments.first,
              originalSegment.status == "pending" else {
            throw AudioImportError.transcodeFailed("找不到待处理的原始文件")
        }
        let originalURL = audioDirectory.appendingPathComponent(originalSegment.fileName)
        guard fileManager.fileExists(atPath: originalURL.path) else {
            throw AudioImportError.transcodeFailed("原始文件不存在: \(originalSegment.fileName)")
        }
        
        // 转码
        let tempDir = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: tempDir) }
        
        let transcodedFile = tempDir.appendingPathComponent("\(sessionId).m4a")
        print("[AudioImport] 转码: \(originalURL.path) -> \(transcodedFile.path)")
        try await transcode(input: originalURL, output: transcodedFile)
        onProgress(0.5)
        
        // 获取时长
        let duration = try await getAudioDuration(file: transcodedFile)
        print("[AudioImport] 时长=\(duration)s")
        onProgress(0.6)
        
        // 拆分
        let segmentFiles: [(url: URL, index: Int)]
        if duration > Double(splitDuration) {
            segmentFiles = try await splitAudio(input: transcodedFile, baseName: sessionId, tempDir: tempDir)
            print("[AudioImport] 拆分为 \(segmentFiles.count) 段")
        } else {
            segmentFiles = [(transcodedFile, 0)]
        }
        onProgress(0.8)
        
        // 移动到 audio 目录
        var newSegments: [ImportedSegmentMetadata] = []
        for (fileURL, index) in segmentFiles {
            let fileName: String
            if index == 0 {
                fileName = "\(sessionId).m4a"
            } else {
                fileName = "\(sessionId)_\(String(format: "%02d", index)).m4a"
            }
            
            let destURL = audioDirectory.appendingPathComponent(fileName)
            if fileManager.fileExists(atPath: destURL.path) {
                try fileManager.removeItem(at: destURL)
            }
            try fileManager.copyItem(at: fileURL, to: destURL)
            
            let attrs = try fileManager.attributesOfItem(atPath: destURL.path)
            let fileSize = attrs[.size] as? Int64 ?? 0
            let segDuration = try await getAudioDuration(file: destURL)
            let segStartTime = metadata.sessionStartTime.addingTimeInterval(Double(index) * Double(splitDuration))
            
            newSegments.append(ImportedSegmentMetadata(
                segmentIndex: index,
                fileName: fileName,
                createdAt: segStartTime,
                duration: Int(segDuration),
                fileSize: fileSize,
                status: "completed"
            ))
        }
        
        // 删除原始文件
        try? fileManager.removeItem(at: originalURL)
        
        // 更新元数据
        metadata.segments = newSegments
        metadata.processingStatus = "completed"
        try ImportedSessionMetadata.jsonEncoder.encode(metadata).write(to: jsonURL)
        onProgress(1.0)
        
        // 入队上传
        for (index, seg) in newSegments.enumerated() {
            let convId = "conv_\(sessionId)"
            let isLast = index == newSegments.count - 1
            await MainActor.run {
                iPhoneVaultUploader.shared.enqueueUpload(
                    convId: convId,
                    segmentIndex: seg.segmentIndex,
                    fileName: seg.fileName,
                    recordedAt: seg.createdAt,
                    durationMs: seg.duration.map { $0 * 1000 } ?? 0,
                    source: "iphone_imported",
                    isLastSegment: isLast
                )
            }
        }

        print("[AudioImport] 后台转码完成: \(sessionId), \(newSegments.count) 段")
    }
    
    /// 导入音频文件（流式进度版本）— 一步转码+切分
    func processAudioImportWithProgress(sourceURL: URL, startTime: Date) -> AsyncStream<ImportProgress> {
        AsyncStream { continuation in
            Task {
                do {
                    try ensureAudioDirectory()
                    let baseName = resolveConflict(baseName: generateBaseName(from: startTime))
                    
                    let tempDir = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
                    defer { try? fileManager.removeItem(at: tempDir) }
                    
                    // 获取源文件总时长
                    let totalDuration = try await self.getAudioDuration(file: sourceURL)
                    let totalSegments = max(1, Int(ceil(totalDuration / Double(self.splitDuration))))
                    // 预估每段输出大小: 48kbps * 1800s / 8 = ~10.5MB，短音频按实际时长算
                    let estimatedSegmentSize: Int64 = Int64(48000.0 / 8.0 * min(Double(self.splitDuration), totalDuration))
                    
                    continuation.yield(.preparing(totalDuration: totalDuration, estimatedSegments: totalSegments))
                    continuation.yield(.log("源文件时长: \(String(format: "%.1f", totalDuration))s, 预计 \(totalSegments) 段"))
                    continuation.yield(.transcoding(completedSegments: 0, totalSegments: totalSegments, segmentProgress: 0))
                    
                    let transcodeStart = Date()
                    let sourceAttrs = try FileManager.default.attributesOfItem(atPath: sourceURL.path)
                    let sourceSize = sourceAttrs[.size] as? Int64 ?? 0
                    
                    // 一步转码+切分
                    #if canImport(ffmpegkit)
                    let segPattern = tempDir.appendingPathComponent("\(baseName)_seg_%03d.m4a").path
                    let command: String
                    if totalDuration > Double(self.splitDuration) {
                        command = "-i \"\(sourceURL.path)\" -ac 1 -ar 16000 -b:a 48k -c:a aac -vn -f segment -segment_time \(self.splitDuration) -reset_timestamps 1 -y \"\(segPattern)\""
                    } else {
                        let singleOutput = tempDir.appendingPathComponent("\(baseName)_seg_000.m4a").path
                        command = "-i \"\(sourceURL.path)\" -ac 1 -ar 16000 -b:a 48k -c:a aac -vn -y \"\(singleOutput)\""
                    }
                    continuation.yield(.log("ffmpeg 命令: \(command)"))
                    
                    // 启动文件监控轮询（并行）
                    let monitorTask = Task {
                        var lastCompletedSegments = 0
                        while !Task.isCancelled {
                            try? await Task.sleep(nanoseconds: 500_000_000)
                            let contents = (try? FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
                            let segFiles = contents
                                .filter { $0.lastPathComponent.hasPrefix("\(baseName)_seg_") && $0.pathExtension == "m4a" }
                                .sorted { $0.lastPathComponent < $1.lastPathComponent }
                            
                            let completedSegments = max(0, segFiles.count - 1)
                            let currentSegFile = segFiles.last
                            var segProgress: Double = 0
                            
                            if let currentFile = currentSegFile {
                                let attrs = try? FileManager.default.attributesOfItem(atPath: currentFile.path)
                                let currentSize = (attrs?[.size] as? Int64) ?? 0
                                segProgress = estimatedSegmentSize > 0 ? min(0.95, Double(currentSize) / Double(estimatedSegmentSize)) : 0
                            }
                            
                            if completedSegments != lastCompletedSegments || segProgress > 0 {
                                lastCompletedSegments = completedSegments
                                continuation.yield(.transcoding(
                                    completedSegments: completedSegments,
                                    totalSegments: totalSegments,
                                    segmentProgress: segProgress
                                ))
                            }
                        }
                    }
                    
                    try await self.executeFFmpeg(command: command)
                    monitorTask.cancel()
                    #else
                    // Fallback: AVAssetReader + AVAssetWriter 分段转码
                    continuation.yield(.log("FFmpegKit 未集成, 使用 AVFoundation 分段转码"))
                    try await self.transcodeSegmented(
                        input: sourceURL,
                        baseName: baseName,
                        totalDuration: totalDuration,
                        tempDir: tempDir,
                        onProgress: { completedSegIndex, total, segProgress in
                            continuation.yield(.transcoding(
                                completedSegments: completedSegIndex,
                                totalSegments: total,
                                segmentProgress: segProgress
                            ))
                        }
                    )
                    #endif
                    
                    let transcodeTime = Date().timeIntervalSince(transcodeStart)
                    ImportSpeedTracker.shared.recordTranscode(fileSize: sourceSize, duration: transcodeTime)
                    
                    // 收集输出文件
                    let contents = try fileManager.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)
                    let segFiles = contents
                        .filter { $0.lastPathComponent.hasPrefix("\(baseName)_seg_") && $0.pathExtension == "m4a" }
                        .sorted { $0.lastPathComponent < $1.lastPathComponent }
                    
                    continuation.yield(.transcoding(completedSegments: segFiles.count, totalSegments: segFiles.count, segmentProgress: 1.0))
                    continuation.yield(.log("转码+切分完成: 耗时 \(String(format: "%.1f", transcodeTime))s, \(segFiles.count) 段"))
                    
                    // 生成元数据
                    continuation.yield(.generatingMetadata)
                    
                    var segments: [ImportedSegmentMetadata] = []
                    for (index, fileURL) in segFiles.enumerated() {
                        let fileName: String
                        if index == 0 {
                            fileName = "\(baseName).m4a"
                        } else {
                            fileName = "\(baseName)_\(String(format: "%02d", index)).m4a"
                        }
                        
                        let destURL = self.audioDirectory.appendingPathComponent(fileName)
                        if fileManager.fileExists(atPath: destURL.path) {
                            try fileManager.removeItem(at: destURL)
                        }
                        try fileManager.copyItem(at: fileURL, to: destURL)
                        
                        let attrs = try fileManager.attributesOfItem(atPath: destURL.path)
                        let fileSize = attrs[.size] as? Int64 ?? 0
                        let segDuration = try await self.getAudioDuration(file: destURL)
                        let segmentStartTime = startTime.addingTimeInterval(Double(index) * Double(self.splitDuration))
                        
                        segments.append(ImportedSegmentMetadata(
                            segmentIndex: index,
                            fileName: fileName,
                            createdAt: segmentStartTime,
                            duration: Int(segDuration),
                            fileSize: fileSize,
                            status: "completed"
                        ))
                    }
                    
                    let metadata = ImportedSessionMetadata(
                        sessionId: baseName,
                        sessionStartTime: startTime,
                        segments: segments
                    )
                    let jsonURL = self.audioDirectory.appendingPathComponent("\(baseName).json")
                    let jsonData = try ImportedSessionMetadata.jsonEncoder.encode(metadata)
                    try jsonData.write(to: jsonURL)
                    
                    continuation.yield(.log("元数据已写入: \(baseName).json, \(segments.count) 段"))

                    // 入队上传
                    for (index, seg) in segments.enumerated() {
                        let convId = "conv_\(baseName)"
                        let isLast = index == segments.count - 1
                        await MainActor.run {
                            iPhoneVaultUploader.shared.enqueueUpload(
                                convId: convId,
                                segmentIndex: seg.segmentIndex,
                                fileName: seg.fileName,
                                recordedAt: seg.createdAt,
                                durationMs: seg.duration.map { $0 * 1000 } ?? 0,
                                source: "iphone_imported",
                                isLastSegment: isLast
                            )
                        }
                    }

                    continuation.yield(.completed)
                } catch {
                    continuation.yield(.log("错误: \(error.localizedDescription)"))
                    continuation.yield(.failed(error))
                }
                continuation.finish()
            }
        }
    }
    
    /// 执行 ffmpeg 命令（统一入口）
    private func executeFFmpeg(command: String) async throws {
        #if canImport(ffmpegkit)
        return try await withCheckedThrowingContinuation { continuation in
            FFmpegKit.executeAsync(command) { session in
                guard let session = session else {
                    continuation.resume(throwing: AudioImportError.transcodeFailed("session is nil"))
                    return
                }
                let returnCode = session.getReturnCode()
                if ReturnCode.isSuccess(returnCode) {
                    continuation.resume()
                } else if ReturnCode.isCancel(returnCode) {
                    continuation.resume(throwing: AudioImportError.cancelled)
                } else {
                    let log = session.getOutput() ?? "unknown error"
                    continuation.resume(throwing: AudioImportError.transcodeFailed(log))
                }
            }
        }
        #else
        throw AudioImportError.transcodeFailed("FFmpegKit 未集成")
        #endif
    }
    
    /// Fallback: 使用 AVAssetReader + AVAssetWriter 按 timeRange 分段转码，避免完整中间文件
    private func transcodeSegmented(
        input: URL,
        baseName: String,
        totalDuration: Double,
        tempDir: URL,
        onProgress: @escaping @Sendable (Int, Int, Double) -> Void
    ) async throws {
        let asset = AVURLAsset(url: input)
        guard let audioTrack = try await asset.loadTracks(withMediaType: .audio).first else {
            throw AudioImportError.transcodeFailed("没有音频轨道")
        }
        
        let sampleRate: Double = 16000
        let totalSegments = max(1, Int(ceil(totalDuration / Double(splitDuration))))
        
        for segIndex in 0..<totalSegments {
            let segStart = Double(segIndex) * Double(splitDuration)
            let segEnd = min(segStart + Double(splitDuration), totalDuration)
            let segDuration = segEnd - segStart
            let expectedSamples = Int64(segDuration * sampleRate)
            let startTime = CMTime(seconds: segStart, preferredTimescale: 44100)
            let endTime = CMTime(seconds: segEnd, preferredTimescale: 44100)
            let timeRange = CMTimeRange(start: startTime, end: endTime)
            
            let segFileName = "\(baseName)_seg_\(String(format: "%03d", segIndex)).m4a"
            let segURL = tempDir.appendingPathComponent(segFileName)
            
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = timeRange
            
            let readerSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 16000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let readerOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: readerSettings)
            reader.add(readerOutput)
            
            let writer = try AVAssetWriter(outputURL: segURL, fileType: .m4a)
            let writerSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 16000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 48000
            ]
            let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: writerSettings)
            writer.add(writerInput)
            
            reader.startReading()
            guard reader.status == .reading else {
                throw AudioImportError.transcodeFailed("AVAssetReader 启动失败 (seg \(segIndex)): \(reader.error?.localizedDescription ?? "unknown")")
            }
            writer.startWriting()
            guard writer.status == .writing else {
                throw AudioImportError.transcodeFailed("AVAssetWriter 启动失败 (seg \(segIndex)): \(writer.error?.localizedDescription ?? "unknown")")
            }
            writer.startSession(atSourceTime: startTime)
            
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                let queue = DispatchQueue(label: "app.hemory.audio.segment.\(segIndex)")
                var samplesWritten: Int64 = 0
                var lastReportedPercent: Int = -1
                writerInput.requestMediaDataWhenReady(on: queue) {
                    while writerInput.isReadyForMoreMediaData {
                        if reader.status == .failed {
                            writerInput.markAsFinished()
                            writer.cancelWriting()
                            cont.resume(throwing: AudioImportError.transcodeFailed(reader.error?.localizedDescription ?? "reader failed"))
                            return
                        }
                        if let buffer = readerOutput.copyNextSampleBuffer() {
                            let numSamples = Int64(CMSampleBufferGetNumSamples(buffer))
                            if !writerInput.append(buffer) {
                                writerInput.markAsFinished()
                                writer.cancelWriting()
                                cont.resume(throwing: AudioImportError.transcodeFailed(writer.error?.localizedDescription ?? "append failed"))
                                return
                            }
                            samplesWritten += numSamples
                            if expectedSamples > 0 {
                                let percent = Int(Double(samplesWritten) / Double(expectedSamples) * 100)
                                if percent > lastReportedPercent {
                                    lastReportedPercent = percent
                                    let segProgress = min(0.99, Double(samplesWritten) / Double(expectedSamples))
                                    onProgress(segIndex, totalSegments, segProgress)
                                }
                            }
                        } else {
                            writerInput.markAsFinished()
                            writer.finishWriting {
                                if writer.status == .completed {
                                    cont.resume()
                                } else {
                                    cont.resume(throwing: AudioImportError.transcodeFailed(writer.error?.localizedDescription ?? "writer failed"))
                                }
                            }
                            return
                        }
                    }
                }
            }
            
            onProgress(segIndex + 1, totalSegments, 0)
        }
    }
    
    private func formatBytes(_ bytes: Int64) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        else if bytes < 1024 * 1024 { return String(format: "%.1f KB", Double(bytes) / 1024.0) }
        else { return String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0)) }
    }
    
    /// 导入音频文件的完整流程（保留兼容）
    /// - Parameters:
    ///   - sourceURL: 源文件 URL
    ///   - startTime: 用户设定的开始时间
    /// - Returns: 生成的元数据
    func processAudioImport(sourceURL: URL, startTime: Date) async throws -> ImportedSessionMetadata {
        print("[AudioImport] 开始导入: \(sourceURL.lastPathComponent), path=\(sourceURL.path)")
        print("[AudioImport] 文件存在: \(fileManager.fileExists(atPath: sourceURL.path)), 可读: \(fileManager.isReadableFile(atPath: sourceURL.path))")
        
        try ensureAudioDirectory()
        
        let baseName = resolveConflict(baseName: generateBaseName(from: startTime))
        print("[AudioImport] baseName=\(baseName), audioDir=\(audioDirectory.path)")
        
        let tempDir = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
        print("[AudioImport] tempDir=\(tempDir.path)")
        
        defer {
            try? fileManager.removeItem(at: tempDir)
        }
        
        // Step 1: 转码为统一规格
        let transcodedFile = tempDir.appendingPathComponent("\(baseName).m4a")
        print("[AudioImport] Step 1: 转码 \(sourceURL.path) -> \(transcodedFile.path)")
        do {
            try await transcode(input: sourceURL, output: transcodedFile)
            print("[AudioImport] 转码完成, 输出文件存在: \(fileManager.fileExists(atPath: transcodedFile.path))")
        } catch {
            print("[AudioImport] 转码失败: \(error.localizedDescription)")
            throw error
        }
        
        // Step 2: 获取音频时长
        let duration: Double
        do {
            duration = try await getAudioDuration(file: transcodedFile)
            print("[AudioImport] Step 2: 时长=\(duration)s")
        } catch {
            print("[AudioImport] 获取时长失败: \(error.localizedDescription)")
            throw error
        }
        
        // Step 3: 拆分（如果超过 30 分钟）
        let segmentFiles: [(url: URL, index: Int)]
        if duration > Double(splitDuration) {
            print("[AudioImport] Step 3: 需要拆分, 时长 \(duration)s > \(splitDuration)s")
            segmentFiles = try await splitAudio(input: transcodedFile, baseName: baseName, tempDir: tempDir)
            print("[AudioImport] 拆分完成, \(segmentFiles.count) 段")
        } else {
            print("[AudioImport] Step 3: 无需拆分")
            segmentFiles = [(transcodedFile, 0)]
        }
        
        // Step 4: 移动到 audio 目录，生成元数据
        print("[AudioImport] Step 4: 移动文件到 audio 目录")
        var segments: [ImportedSegmentMetadata] = []
        for (fileURL, index) in segmentFiles {
            let fileName: String
            if index == 0 {
                fileName = "\(baseName).m4a"
            } else {
                fileName = "\(baseName)_\(String(format: "%02d", index)).m4a"
            }
            
            let destURL = audioDirectory.appendingPathComponent(fileName)
            if fileManager.fileExists(atPath: destURL.path) {
                try fileManager.removeItem(at: destURL)
            }
            print("[AudioImport] 复制 \(fileURL.path) -> \(destURL.path)")
            try fileManager.copyItem(at: fileURL, to: destURL)
            
            let attrs = try fileManager.attributesOfItem(atPath: destURL.path)
            let fileSize = attrs[.size] as? Int64 ?? 0
            let segDuration = try await getAudioDuration(file: destURL)
            
            let segmentStartTime = startTime.addingTimeInterval(Double(index) * Double(splitDuration))
            
            segments.append(ImportedSegmentMetadata(
                segmentIndex: index,
                fileName: fileName,
                createdAt: segmentStartTime,
                duration: Int(segDuration),
                fileSize: fileSize,
                status: "completed"
            ))
        }
        
        // Step 5: 生成元数据 JSON
        let metadata = ImportedSessionMetadata(
            sessionId: baseName,
            sessionStartTime: startTime,
            segments: segments
        )
        
        let jsonURL = audioDirectory.appendingPathComponent("\(baseName).json")
        let jsonData = try ImportedSessionMetadata.jsonEncoder.encode(metadata)
        try jsonData.write(to: jsonURL)
        
        print("[AudioImport] Step 5: 元数据已写入 \(jsonURL.path), \(segments.count) 段")

        // 入队上传
        for (index, seg) in segments.enumerated() {
            let convId = "conv_\(baseName)"
            let isLast = index == segments.count - 1
            await MainActor.run {
                iPhoneVaultUploader.shared.enqueueUpload(
                    convId: convId,
                    segmentIndex: seg.segmentIndex,
                    fileName: seg.fileName,
                    recordedAt: seg.createdAt,
                    durationMs: seg.duration.map { $0 * 1000 } ?? 0,
                    source: "iphone_imported",
                    isLastSegment: isLast
                )
            }
        }

        return metadata
    }
    
    // MARK: - FFmpeg Operations
    
    /// 转码为 AAC-LC, 16kHz, mono, 48kbps, M4A
    private func transcode(input: URL, output: URL) async throws {
        #if canImport(ffmpegkit)
        let command = "-i \"\(input.path)\" -ac 1 -ar 16000 -b:a 48k -c:a aac -vn -y \"\(output.path)\""
        
        return try await withCheckedThrowingContinuation { continuation in
            FFmpegKit.executeAsync(command) { session in
                guard let session = session else {
                    continuation.resume(throwing: AudioImportError.transcodeFailed("session is nil"))
                    return
                }
                let returnCode = session.getReturnCode()
                if ReturnCode.isSuccess(returnCode) {
                    continuation.resume()
                } else if ReturnCode.isCancel(returnCode) {
                    continuation.resume(throwing: AudioImportError.cancelled)
                } else {
                    let log = session.getOutput() ?? "unknown error"
                    continuation.resume(throwing: AudioImportError.transcodeFailed(log))
                }
            }
        }
        #else
        // FFmpegKit 未集成，使用 AVAssetReader + AVAssetWriter 精确控制转码参数 (16kHz/mono/48kbps AAC)
        print("[AudioImport] transcode: FFmpegKit 未集成, 使用 AVAssetReader+AVAssetWriter")
        print("[AudioImport] 源文件存在: \(fileManager.fileExists(atPath: input.path)), 可读: \(fileManager.isReadableFile(atPath: input.path))")
        
        let asset = AVURLAsset(url: input)
        let reader = try AVAssetReader(asset: asset)
        guard let audioTrack = try await asset.loadTracks(withMediaType: .audio).first else {
            throw AudioImportError.transcodeFailed("没有音频轨道")
        }
        
        let readerSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let readerOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: readerSettings)
        reader.add(readerOutput)
        
        let writer = try AVAssetWriter(outputURL: output, fileType: .m4a)
        let writerSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 48000
        ]
        let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: writerSettings)
        writer.add(writerInput)
        
        reader.startReading()
        guard reader.status == .reading else {
            throw AudioImportError.transcodeFailed("AVAssetReader 启动失败: \(reader.error?.localizedDescription ?? "unknown")")
        }
        writer.startWriting()
        guard writer.status == .writing else {
            throw AudioImportError.transcodeFailed("AVAssetWriter 启动失败: \(writer.error?.localizedDescription ?? "unknown")")
        }
        writer.startSession(atSourceTime: .zero)
        
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let queue = DispatchQueue(label: "app.hemory.audio.transcode")
            writerInput.requestMediaDataWhenReady(on: queue) {
                while writerInput.isReadyForMoreMediaData {
                    if reader.status == .failed {
                        writerInput.markAsFinished()
                        writer.cancelWriting()
                        continuation.resume(throwing: AudioImportError.transcodeFailed(reader.error?.localizedDescription ?? "reader failed"))
                        return
                    }
                    if let buffer = readerOutput.copyNextSampleBuffer() {
                        if !writerInput.append(buffer) {
                            writerInput.markAsFinished()
                            writer.cancelWriting()
                            continuation.resume(throwing: AudioImportError.transcodeFailed(writer.error?.localizedDescription ?? "append failed"))
                            return
                        }
                    } else {
                        writerInput.markAsFinished()
                        writer.finishWriting {
                            if writer.status == .completed {
                                print("[AudioImport] AVAssetWriter 转码完成")
                                continuation.resume()
                            } else {
                                continuation.resume(throwing: AudioImportError.transcodeFailed(writer.error?.localizedDescription ?? "writer failed"))
                            }
                        }
                        return
                    }
                }
            }
        }
        #endif
    }
    
    /// 获取音频时长（秒）
    private func getAudioDuration(file: URL) async throws -> Double {
        #if canImport(ffmpegkit)
        return try await withCheckedThrowingContinuation { continuation in
            let command = "-i \"\(file.path)\" -show_entries format=duration -v quiet -of csv=p=0"
            FFprobeKit.executeAsync(command) { session in
                guard let session = session,
                      let output = session.getOutput(),
                      let duration = Double(output.trimmingCharacters(in: .whitespacesAndNewlines)),
                      duration > 0 else {
                    continuation.resume(throwing: AudioImportError.transcodeFailed("无法获取音频时长"))
                    return
                }
                continuation.resume(returning: duration)
            }
        }
        #else
        // FFmpegKit 未集成，使用 AVFoundation 获取时长
        let asset = AVURLAsset(url: file)
        let duration = try await asset.load(.duration)
        return CMTimeGetSeconds(duration)
        #endif
    }
    
    /// 按 30 分钟拆分音频
    private func splitAudio(input: URL, baseName: String, tempDir: URL) async throws -> [(url: URL, index: Int)] {
        #if canImport(ffmpegkit)
        let pattern = tempDir.appendingPathComponent("\(baseName)_seg_%03d.m4a").path
        let command = "-i \"\(input.path)\" -f segment -segment_time \(splitDuration) -c copy -reset_timestamps 1 -y \"\(pattern)\""
        
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            FFmpegKit.executeAsync(command) { session in
                guard let session = session else {
                    continuation.resume(throwing: AudioImportError.splitFailed("session is nil"))
                    return
                }
                let returnCode = session.getReturnCode()
                if ReturnCode.isSuccess(returnCode) {
                    continuation.resume()
                } else {
                    let log = session.getOutput() ?? "unknown error"
                    continuation.resume(throwing: AudioImportError.splitFailed(log))
                }
            }
        }
        
        let contents = try fileManager.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)
        let segFiles = contents
            .filter { $0.lastPathComponent.hasPrefix("\(baseName)_seg_") && $0.pathExtension == "m4a" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        
        return segFiles.enumerated().map { (index, url) in
            (url, index)
        }
        #else
        // FFmpegKit 未集成，使用 AVAssetExportSession + timeRange 拆分
        let asset = AVURLAsset(url: input)
        let totalDuration = try await getAudioDuration(file: input)
        let totalSeconds = Int(totalDuration)
        
        var results: [(url: URL, index: Int)] = []
        var segmentIndex = 0
        var currentStart = 0
        
        while currentStart < totalSeconds {
            let segEnd = min(currentStart + splitDuration, totalSeconds)
            let startTime = CMTime(seconds: Double(currentStart), preferredTimescale: 44100)
            let endTime = CMTime(seconds: Double(segEnd), preferredTimescale: 44100)
            let timeRange = CMTimeRange(start: startTime, end: endTime)
            
            let segFileName = "\(baseName)_seg_\(String(format: "%03d", segmentIndex)).m4a"
            let segURL = tempDir.appendingPathComponent(segFileName)
            
            guard let exportSession = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
                throw AudioImportError.splitFailed("无法创建 AVAssetExportSession")
            }
            exportSession.outputURL = segURL
            exportSession.outputFileType = .m4a
            exportSession.timeRange = timeRange
            
            await exportSession.export()
            
            switch exportSession.status {
            case .completed:
                results.append((segURL, segmentIndex))
            case .cancelled:
                throw AudioImportError.cancelled
            default:
                throw AudioImportError.splitFailed(exportSession.error?.localizedDescription ?? "unknown")
            }
            
            segmentIndex += 1
            currentStart = segEnd
        }
        
        print("[AudioImport] AVFoundation 拆分完成: \(results.count) 段")
        return results
        #endif
    }
}
