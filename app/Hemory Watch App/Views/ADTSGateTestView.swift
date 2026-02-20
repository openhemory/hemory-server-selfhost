//
//  ADTSGateTestView.swift
//  Hemory Watch App
//
//  G0 Gate 验证界面：真机验证 AVAudioRecorder -> ADTS 可行性
//  在 Settings 中入口，运行后输出结构化结论
//

import SwiftUI
import AVFoundation

struct ADTSGateTestView: View {
    @State private var testLog: [String] = []
    @State private var isRunning = false
    @State private var testResult: TestResult = .pending
    
    enum TestResult {
        case pending, passed, failed
        
        var label: String {
            switch self {
            case .pending: return "待验证"
            case .passed: return "✅ G0 通过"
            case .failed: return "❌ G0 不通过"
            }
        }
        
        var color: Color {
            switch self {
            case .pending: return .gray
            case .passed: return .green
            case .failed: return .red
            }
        }
    }
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("ADTS G0 验证")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                
                Text(testResult.label)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(testResult.color)
                
                if isRunning {
                    ProgressView()
                        .tint(.blue)
                }
                
                Button(isRunning ? "运行中..." : "开始验证") {
                    runGateTest()
                }
                .disabled(isRunning)
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                
                ForEach(Array(testLog.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(.white.opacity(0.8))
                }
            }
            .padding(.horizontal, 8)
        }
    }
    
    private func log(_ msg: String) {
        testLog.append(msg)
        LogManager.shared.info(.recording, "[G0] \(msg)")
    }
    
    private func runGateTest() {
        isRunning = true
        testLog = []
        testResult = .pending
        
        Task {
            let passed = await performTest()
            await MainActor.run {
                testResult = passed ? .passed : .failed
                isRunning = false
            }
        }
    }
    
    // MARK: - 核心测试流程
    
    private func performTest() async -> Bool {
        await MainActor.run { log("=== G0 Gate 验证开始 ===") }
        
        // Step 1: 尝试创建 ADTS 录音
        await MainActor.run { log("Step 1: 创建 ADTS AVAudioRecorder") }
        
        let testDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("adts_g0_test_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: testDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: testDir) }
        
        // 配置音频会话
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default)
            try session.setActive(true)
            await MainActor.run { log("  音频会话已激活") }
        } catch {
            await MainActor.run { log("  ❌ 音频会话失败: \(error.localizedDescription)") }
            return false
        }
        
        // Step 2: 测试 ADTS 文件类型配置
        await MainActor.run { log("Step 2: 测试 ADTS 录音配置") }
        
        let testFileURL = testDir.appendingPathComponent("test.aac")
        
        // 尝试方案 1: 使用 AVAudioFileTypeKey (如果 SDK 支持)
        var settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 48000,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        
        // 尝试添加 ADTS 文件类型（如果可用）
        #if canImport(AudioToolbox)
        if #available(watchOS 4.0, *) {
            // kAudioFileAAC_ADTSType 的值是 'adts' (0x61647473)
            settings[AVAudioFileTypeKey] = 0x61647473
        }
        #endif
        
        let recorder: AVAudioRecorder
        do {
            recorder = try AVAudioRecorder(url: testFileURL, settings: settings)
            await MainActor.run { log("  ✅ AVAudioRecorder 创建成功 (ADTS type)") }
        } catch {
            await MainActor.run { log("  ❌ AVAudioRecorder 创建失败: \(error.localizedDescription)") }
            
            // 回退测试：不指定 AVAudioFileTypeKey，仅用 .aac 扩展名
            await MainActor.run { log("  尝试回退：仅用 .aac 扩展名") }
            let fallbackSettings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 16000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 48000,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]
            do {
                let fallbackRecorder = try AVAudioRecorder(url: testFileURL, settings: fallbackSettings)
                await MainActor.run { log("  ⚠️ 回退创建成功（无 FileTypeKey）") }
                return await runRecordAndVerify(recorder: fallbackRecorder, fileURL: testFileURL, testDir: testDir)
            } catch {
                await MainActor.run { log("  ❌ 回退也失败: \(error.localizedDescription)") }
                return false
            }
        }
        
        return await runRecordAndVerify(recorder: recorder, fileURL: testFileURL, testDir: testDir)
    }
    
    private func runRecordAndVerify(recorder: AVAudioRecorder, fileURL: URL, testDir: URL) async -> Bool {
        // Step 3: 录制 5 秒
        await MainActor.run { log("Step 3: 录制 5 秒...") }
        
        recorder.record()
        try? await Task.sleep(for: .seconds(5))
        recorder.stop()
        
        // 检查文件是否存在
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            await MainActor.run { log("  ❌ 录音文件不存在") }
            return false
        }
        
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int) ?? 0
        await MainActor.run { log("  文件大小: \(fileSize) bytes") }
        
        // Step 4: 字节级 ADTS 校验
        await MainActor.run { log("Step 4: ADTS 字节级校验") }
        
        guard let data = try? Data(contentsOf: fileURL) else {
            await MainActor.run { log("  ❌ 无法读取文件") }
            return false
        }
        
        // 检查前两字节是否为 ADTS syncword
        if data.count >= 2 {
            let byte0 = data[0]
            let byte1 = data[1]
            let hasSyncword = byte0 == 0xFF && (byte1 & 0xF0) == 0xF0
            await MainActor.run { log("  首字节: 0x\(String(format: "%02X%02X", byte0, byte1)) \(hasSyncword ? "✅ ADTS" : "❌ 非 ADTS")") }
            
            if !hasSyncword {
                // 检查是否为 M4A (ftyp box)
                if data.count >= 8 {
                    let ftypCheck = String(data: data[4..<8], encoding: .ascii)
                    await MainActor.run { log("  文件头标识: \(ftypCheck ?? "unknown") (可能是 M4A 容器)") }
                }
                await MainActor.run { log("  ❌ 产物不是 ADTS 格式") }
                return false
            }
        }
        
        // 逐帧解析
        guard let result = ADTSVerificationService.validateADTSData(data) else {
            await MainActor.run { log("  ❌ ADTS 帧解析失败") }
            return false
        }
        
        await MainActor.run {
            log("  帧数: \(result.frameCount)")
            log("  有效字节: \(result.lastGoodOffset) / \(data.count)")
            log("  损失字节: \(data.count - result.lastGoodOffset)")
        }
        
        if result.frameCount == 0 {
            await MainActor.run { log("  ❌ 无有效 ADTS 帧") }
            return false
        }
        
        // 检查第一帧参数
        if let firstFrame = ADTSVerificationService.parseADTSHeader(from: data, at: 0) {
            await MainActor.run {
                log("  首帧: profile=\(firstFrame.profile) sr_idx=\(firstFrame.samplingFrequencyIndex) ch=\(firstFrame.channelConfiguration) len=\(firstFrame.frameLength)")
            }
        }
        
        // Step 5: 播放验证
        await MainActor.run { log("Step 5: AVAudioPlayer 播放验证") }
        
        do {
            let player = try AVAudioPlayer(contentsOf: fileURL)
            let canPlay = player.prepareToPlay()
            let duration = player.duration
            await MainActor.run { log("  播放准备: \(canPlay ? "✅" : "❌"), 时长: \(String(format: "%.1f", duration))s") }
            
            if !canPlay || duration < 3.0 {
                await MainActor.run { log("  ❌ 播放验证失败") }
                return false
            }
        } catch {
            await MainActor.run { log("  ❌ AVAudioPlayer 失败: \(error.localizedDescription)") }
            return false
        }
        
        // Step 6: 模拟强杀恢复
        await MainActor.run { log("Step 6: 模拟强杀恢复") }
        
        let truncatedURL = testDir.appendingPathComponent("truncated.aac")
        // 截断最后 200 字节模拟强杀
        let truncatedData = data.prefix(max(data.count - 200, 0))
        do {
            try truncatedData.write(to: truncatedURL)
            
            if let recovered = ADTSVerificationService.recoverADTSFile(truncatedURL) {
                let recoveredData = try Data(contentsOf: recovered)
                let recoveredResult = ADTSVerificationService.validateADTSData(recoveredData)
                
                await MainActor.run {
                    log("  截断前: \(data.count) bytes, \(result.frameCount) frames")
                    log("  截断后: \(truncatedData.count) bytes")
                    log("  恢复后: \(recoveredData.count) bytes, \(recoveredResult?.frameCount ?? 0) frames")
                }
                
                // 验证恢复后可播放
                let recoveredPlayer = try AVAudioPlayer(contentsOf: recovered)
                let canPlay = recoveredPlayer.prepareToPlay()
                await MainActor.run { log("  恢复后播放: \(canPlay ? "✅" : "❌")") }
                
                if !canPlay {
                    await MainActor.run { log("  ❌ 恢复后不可播放") }
                    return false
                }
            } else {
                await MainActor.run { log("  ❌ 恢复失败") }
                return false
            }
        } catch {
            await MainActor.run { log("  ❌ 模拟强杀测试失败: \(error.localizedDescription)") }
            return false
        }
        
        await MainActor.run { log("=== G0 Gate 验证完成 ===") }
        return true
    }
}
