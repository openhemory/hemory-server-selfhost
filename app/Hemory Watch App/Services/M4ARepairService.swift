//
//  M4ARepairService.swift
//  Hemory Watch App
//
//  修复损坏的 M4A 文件（缺少 moov atom）
//  用于恢复 force-kill 时中断的录音
//
//  修复策略：
//  1. 如果存在 .aac sidecar（ADTS 格式），从 sidecar 重封装
//  2. 如果 mdat 中数据是 ADTS 格式，用 AVAudioFile 转码
//  3. 手动构建 moov（使用 sidecar 帧索引或平均帧大小估算）
//  4. 降级修复：即使 isPlayable 失败也保留文件
//

import Foundation
import AVFoundation

class M4ARepairService {

    // 录音固定参数（必须与 RecordingViewModel 一致）
    static let sampleRate: UInt32 = 16000
    static let channels: UInt32 = 1
    static let samplesPerFrame: UInt32 = 1024
    static let bitRate: UInt32 = 48000

    // MARK: - Public API

    /// 检查文件是否可播放
    static func isPlayable(_ url: URL) -> Bool {
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            return player.duration > 0
        } catch {
            return false
        }
    }

    /// 检查文件是否需要修复
    static func needsRepair(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            LogManager.shared.warning(.recording, "M4ARepair: needsRepair - cannot read file: \(url.lastPathComponent)")
            return false
        }
        if data.count < 100 {
            LogManager.shared.warning(.recording, "M4ARepair: needsRepair - file too small: \(url.lastPathComponent) (\(data.count) bytes)")
            return false
        }
        let atoms = parseTopLevelAtoms(data)
        let types = atoms.map { $0.type }
        LogManager.shared.debug(.recording, "M4ARepair: needsRepair - \(url.lastPathComponent): \(data.count) bytes, atoms: \(types.joined(separator: ", "))")

        let hasMdat = types.contains("mdat")
        let hasMoov = types.contains("moov")
        let hasFtyp = types.contains("ftyp")

        if hasMdat && !hasMoov {
            LogManager.shared.info(.recording, "M4ARepair: needsRepair - YES (has mdat but no moov): \(url.lastPathComponent)")
            return true
        }
        if hasFtyp && !hasMdat && !hasMoov && atoms.count == 1 {
            if data.count > Int(atoms[0].size) + 1000 {
                LogManager.shared.info(.recording, "M4ARepair: needsRepair - YES (ftyp only, extra data): \(url.lastPathComponent)")
                return true
            }
        }
        if !hasFtyp && !hasMdat && !hasMoov && data.count > 1000 {
            LogManager.shared.info(.recording, "M4ARepair: needsRepair - YES (no recognized atoms): \(url.lastPathComponent)")
            return true
        }

        LogManager.shared.debug(.recording, "M4ARepair: needsRepair - NO: \(url.lastPathComponent)")
        return false
    }

    /// 修复损坏的 M4A 文件
    static func repair(_ url: URL) -> URL? {
        LogManager.shared.info(.recording, "M4ARepair: repair starting for \(url.lastPathComponent)")
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            LogManager.shared.error(.recording, "M4ARepair: repair - cannot read file: \(url.lastPathComponent)")
            return nil
        }
        let atoms = parseTopLevelAtoms(data)
        if atoms.contains(where: { $0.type == "moov" }) {
            LogManager.shared.info(.recording, "M4ARepair: repair - already has moov, skipping: \(url.lastPathComponent)")
            return url
        }

        let repairedURL = url.deletingLastPathComponent()
            .appendingPathComponent("repaired_\(url.lastPathComponent)")

        // 策略1: 检查是否有 ADTS sidecar 文件
        let sidecarURL = sidecarURLFor(url)
        if FileManager.default.fileExists(atPath: sidecarURL.path) {
            let result: URL? = autoreleasepool {
                let sidecarSize = (try? FileManager.default.attributesOfItem(atPath: sidecarURL.path)[.size] as? Int64) ?? 0
                LogManager.shared.info(.recording, "M4ARepair: found ADTS sidecar: \(sidecarURL.lastPathComponent) (\(sidecarSize) bytes)")
                if repairFromSidecar(sidecarURL: sidecarURL, outputURL: repairedURL),
                   isPlayable(repairedURL) {
                    LogManager.shared.info(.recording, "M4ARepair: sidecar repair SUCCESS for \(url.lastPathComponent)")
                    cleanupSidecar(sidecarURL)
                    return replaceOriginal(url: url, repairedURL: repairedURL)
                }
                try? FileManager.default.removeItem(at: repairedURL)
                LogManager.shared.warning(.recording, "M4ARepair: sidecar repair FAILED for \(url.lastPathComponent), trying other methods")
                return nil
            }
            if let result { return result }
        }

        let rawAAC = extractRawAAC(from: data, atoms: atoms)
        guard rawAAC.count > 100 else {
            LogManager.shared.error(.recording, "M4ARepair: raw AAC too small: \(rawAAC.count) bytes, cannot repair \(url.lastPathComponent)")
            return nil
        }
        LogManager.shared.info(.recording, "M4ARepair: extracted \(rawAAC.count) bytes raw AAC from \(url.lastPathComponent)")

        // 策略2: 如果 mdat 中数据恰好是 ADTS 格式，用 AVAudioFile 转码
        let adtsResult: URL? = autoreleasepool {
            if repairViaADTS(rawAAC: rawAAC, outputURL: repairedURL), isPlayable(repairedURL) {
                LogManager.shared.info(.recording, "M4ARepair: ADTS repair SUCCESS for \(url.lastPathComponent)")
                cleanupSidecar(sidecarURL)
                return replaceOriginal(url: url, repairedURL: repairedURL)
            }
            try? FileManager.default.removeItem(at: repairedURL)
            return nil
        }
        if let adtsResult { return adtsResult }

        // 策略3: 使用 sidecar 帧索引构建精确 moov
        if let frameSizes = readFrameIndex(for: url) {
            let indexResult: URL? = autoreleasepool {
                LogManager.shared.info(.recording, "M4ARepair: found frame index with \(frameSizes.count) entries for \(url.lastPathComponent)")
                if repairWithFrameIndex(rawAAC: rawAAC, frameSizes: frameSizes, atoms: atoms,
                                         originalData: data, outputURL: repairedURL),
                   isPlayable(repairedURL) {
                    LogManager.shared.info(.recording, "M4ARepair: frame index repair SUCCESS for \(url.lastPathComponent)")
                    cleanupFrameIndex(for: url)
                    cleanupSidecar(sidecarURL)
                    return replaceOriginal(url: url, repairedURL: repairedURL)
                }
                try? FileManager.default.removeItem(at: repairedURL)
                return nil
            }
            if let indexResult { return indexResult }
        }

        // 策略4: 手动构建 moov（平均帧大小估算）— 严格验证
        let estResult: URL? = autoreleasepool {
            if repairViaEstimatedMoov(rawAAC: rawAAC, atoms: atoms, originalData: data, outputURL: repairedURL),
               isPlayable(repairedURL) {
                LogManager.shared.info(.recording, "M4ARepair: estimated moov repair SUCCESS for \(url.lastPathComponent)")
                cleanupFrameIndex(for: url)
                cleanupSidecar(sidecarURL)
                return replaceOriginal(url: url, repairedURL: repairedURL)
            }
            try? FileManager.default.removeItem(at: repairedURL)
            return nil
        }
        if let estResult { return estResult }

        // 策略5: 降级修复 — 即使不完美也保留文件
        LogManager.shared.warning(.recording, "M4ARepair: strict repair failed for \(url.lastPathComponent), trying lenient mode...")
        let lenientResult: URL? = autoreleasepool {
            if repairViaEstimatedMoov(rawAAC: rawAAC, atoms: atoms, originalData: data, outputURL: repairedURL) {
                LogManager.shared.warning(.recording, "M4ARepair: lenient repair completed for \(url.lastPathComponent) (may have playback issues)")
                cleanupFrameIndex(for: url)
                cleanupSidecar(sidecarURL)
                return replaceOriginal(url: url, repairedURL: repairedURL)
            }
            return nil
        }
        if let lenientResult { return lenientResult }

        LogManager.shared.error(.recording, "M4ARepair: ALL repair methods FAILED for \(url.lastPathComponent) (\(data.count) bytes), DISCARDING")
        try? FileManager.default.removeItem(at: repairedURL)
        return nil
    }

    // MARK: - Sidecar Management

    /// 获取 ADTS sidecar 文件路径 (.m4a → .aac)
    static func sidecarURLFor(_ m4aURL: URL) -> URL {
        m4aURL.deletingPathExtension().appendingPathExtension("aac")
    }

    /// 获取帧索引文件路径 (.m4a → .idx)
    static func frameIndexURLFor(_ m4aURL: URL) -> URL {
        m4aURL.deletingPathExtension().appendingPathExtension("idx")
    }

    /// 写入帧大小到索引文件（追加模式，每帧 2 字节 UInt16）
    static func appendFrameSize(_ size: UInt16, to indexURL: URL) {
        var s = size.bigEndian
        let data = Data(bytes: &s, count: 2)
        if let handle = try? FileHandle(forWritingTo: indexURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            handle.closeFile()
        } else {
            try? data.write(to: indexURL)
        }
    }

    /// 读取帧索引文件
    static func readFrameIndex(for m4aURL: URL) -> [UInt32]? {
        let indexURL = frameIndexURLFor(m4aURL)
        guard let data = try? Data(contentsOf: indexURL), data.count >= 2 else { return nil }
        var sizes: [UInt32] = []
        for i in stride(from: 0, to: data.count - 1, by: 2) {
            let size = UInt16(data[i]) << 8 | UInt16(data[i + 1])
            sizes.append(UInt32(size))
        }
        return sizes.isEmpty ? nil : sizes
    }

    private static func cleanupSidecar(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    private static func cleanupFrameIndex(for m4aURL: URL) {
        try? FileManager.default.removeItem(at: frameIndexURLFor(m4aURL))
    }

    // MARK: - Repair Strategies

    /// 从 ADTS sidecar 重封装为 M4A
    private static func repairFromSidecar(sidecarURL: URL, outputURL: URL) -> Bool {
        do {
            let inputFile = try AVAudioFile(forReading: sidecarURL)
            let outSettings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: Double(sampleRate),
                AVNumberOfChannelsKey: channels,
                AVEncoderBitRateKey: bitRate,
            ]
            let outputFile = try AVAudioFile(
                forWriting: outputURL, settings: outSettings,
                commonFormat: .pcmFormatFloat32, interleaved: false)
            let bufSize: AVAudioFrameCount = 4096
            guard let buf = AVAudioPCMBuffer(pcmFormat: inputFile.processingFormat, frameCapacity: bufSize) else { return false }
            while inputFile.framePosition < inputFile.length {
                try inputFile.read(into: buf)
                try outputFile.write(from: buf)
            }
            LogManager.shared.debug(.recording, "M4ARepair: repairFromSidecar - converted \(inputFile.length) frames")
            return true
        } catch {
            LogManager.shared.error(.recording, "M4ARepair: repairFromSidecar error: \(error.localizedDescription)")
            return false
        }
    }

    /// 如果 mdat 中数据是 ADTS 格式，用 AVAudioFile 转码
    private static func repairViaADTS(rawAAC: Data, outputURL: URL) -> Bool {
        guard rawAAC.count > 2, rawAAC[0] == 0xFF, (rawAAC[1] & 0xF0) == 0xF0 else {
            return false
        }
        LogManager.shared.debug(.recording, "M4ARepair: repairViaADTS - data is ADTS format (\(rawAAC.count) bytes), converting via AVAudioFile")
        let tempURL = outputURL.deletingLastPathComponent().appendingPathComponent("temp_adts.aac")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        do {
            try rawAAC.write(to: tempURL)
            let inputFile = try AVAudioFile(forReading: tempURL)
            let outSettings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: Double(sampleRate),
                AVNumberOfChannelsKey: channels,
                AVEncoderBitRateKey: bitRate,
            ]
            let outputFile = try AVAudioFile(
                forWriting: outputURL, settings: outSettings,
                commonFormat: .pcmFormatFloat32, interleaved: false)
            let bufSize: AVAudioFrameCount = 4096
            guard let buf = AVAudioPCMBuffer(pcmFormat: inputFile.processingFormat, frameCapacity: bufSize) else { return false }
            while inputFile.framePosition < inputFile.length {
                try inputFile.read(into: buf)
                try outputFile.write(from: buf)
            }
            LogManager.shared.debug(.recording, "M4ARepair: repairViaADTS - converted \(inputFile.length) frames")
            return true
        } catch {
            LogManager.shared.error(.recording, "M4ARepair: repairViaADTS error: \(error.localizedDescription)")
            return false
        }
    }

    /// 使用帧索引 sidecar 构建精确的 moov
    private static func repairWithFrameIndex(rawAAC: Data, frameSizes: [UInt32], atoms: [Atom],
                                              originalData: Data, outputURL: URL) -> Bool {
        let ftyp = extractOrBuildFtyp(atoms: atoms, originalData: originalData)

        // 验证帧索引总大小与 rawAAC 大小的一致性
        let indexTotal = frameSizes.reduce(UInt64(0)) { $0 + UInt64($1) }
        let tolerance = Double(abs(Int64(indexTotal) - Int64(rawAAC.count))) / Double(max(rawAAC.count, 1))
        if tolerance > 0.1 {
            LogManager.shared.warning(.recording, "M4ARepair: frame index size mismatch: index=\(indexTotal), mdat=\(rawAAC.count), diff=\(String(format: "%.1f%%", tolerance * 100))")
        }

        return writeRepairedFile(ftyp: ftyp, rawAAC: rawAAC, frameSizes: frameSizes, outputURL: outputURL)
    }

    /// 使用平均帧大小估算构建 moov（不精确，作为最后手段）
    private static func repairViaEstimatedMoov(rawAAC: Data, atoms: [Atom], originalData: Data, outputURL: URL) -> Bool {
        let ftyp = extractOrBuildFtyp(atoms: atoms, originalData: originalData)

        let avgFrameBytes = Double(bitRate) / 8.0 / (Double(sampleRate) / Double(samplesPerFrame))
        let frameCount = max(1, UInt32(Double(rawAAC.count) / avgFrameBytes))
        let avgFrameSize = UInt32(rawAAC.count) / frameCount
        let remainder = UInt32(rawAAC.count) - avgFrameSize * frameCount

        // 构建帧大小数组：最后一帧吸收余数
        var frameSizes = [UInt32](repeating: avgFrameSize, count: Int(frameCount))
        if !frameSizes.isEmpty {
            frameSizes[frameSizes.count - 1] += remainder
        }

        return writeRepairedFile(ftyp: ftyp, rawAAC: rawAAC, frameSizes: frameSizes, outputURL: outputURL)
    }

    // MARK: - Shared Helpers

    private static func extractOrBuildFtyp(atoms: [Atom], originalData: Data) -> Data {
        if let a = atoms.first(where: { $0.type == "ftyp" }) {
            return originalData.subdata(in: Int(a.offset)..<Int(a.offset + a.size))
        }
        return buildFtyp()
    }

    private static func writeRepairedFile(ftyp: Data, rawAAC: Data, frameSizes: [UInt32], outputURL: URL) -> Bool {
        var mdat = Data()
        mdat.append(UInt32(8 + rawAAC.count).be)
        mdat.append("mdat".data(using: .ascii)!)
        mdat.append(rawAAC)

        let mdatDataOffset = UInt32(ftyp.count + 8)
        let frameCount = UInt32(frameSizes.count)
        let moov = buildMoov(frameCount: frameCount, frameSizes: frameSizes, mdatDataOffset: mdatDataOffset)

        var out = Data()
        out.append(ftyp)
        out.append(mdat)
        out.append(moov)
        do {
            try out.write(to: outputURL)
            LogManager.shared.debug(.recording, "M4ARepair: writeRepairedFile - wrote \(out.count) bytes (ftyp=\(ftyp.count), mdat=\(mdat.count), moov=\(moov.count), frames=\(frameCount))")
            return true
        } catch {
            LogManager.shared.error(.recording, "M4ARepair: writeRepairedFile FAILED: \(error.localizedDescription)")
            return false
        }
    }

    private static func replaceOriginal(url: URL, repairedURL: URL) -> URL? {
        do {
            let repairedSize = (try? FileManager.default.attributesOfItem(atPath: repairedURL.path)[.size] as? Int64) ?? 0
            LogManager.shared.info(.recording, "M4ARepair: replaceOriginal - replacing \(url.lastPathComponent) with repaired file (\(repairedSize) bytes)")
            try FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: repairedURL, to: url)
            LogManager.shared.info(.recording, "M4ARepair: replaceOriginal SUCCESS - \(url.lastPathComponent)")
            return url
        } catch {
            LogManager.shared.error(.recording, "M4ARepair: replaceOriginal FAILED: \(error.localizedDescription), keeping repaired at \(repairedURL.lastPathComponent)")
            return repairedURL
        }
    }

    // MARK: - Atom Parsing

    struct Atom {
        let type: String
        let offset: UInt64
        let size: UInt64
    }

    private static func parseTopLevelAtoms(_ data: Data) -> [Atom] {
        var atoms: [Atom] = []
        var offset: UInt64 = 0
        while offset + 8 <= data.count {
            let sizeBytes = data.subdata(in: Int(offset)..<Int(offset + 4))
            let typeBytes = data.subdata(in: Int(offset + 4)..<Int(offset + 8))
            var size = UInt64(sizeBytes.withUnsafeBytes { $0.load(as: UInt32.self).bigEndian })
            let type = String(data: typeBytes, encoding: .ascii) ?? ""
            let valid = type.count == 4 && type.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == " ") }
            if !valid { break }
            if size == 0 { size = UInt64(data.count) - offset }
            if size == 1 || size < 8 { break }
            atoms.append(Atom(type: type, offset: offset, size: size))
            if offset + size >= data.count { break }
            offset += size
        }
        return atoms
    }

    private static func extractRawAAC(from data: Data, atoms: [Atom]) -> Data {
        if let m = atoms.first(where: { $0.type == "mdat" }) {
            let s = Int(m.offset) + 8
            let e = min(Int(m.offset + m.size), data.count)
            return s < e ? data.subdata(in: s..<e) : Data()
        }
        if let f = atoms.first(where: { $0.type == "ftyp" }) {
            let s = Int(f.offset + f.size)
            return s < data.count ? data.subdata(in: s..<data.count) : Data()
        }
        return data
    }

    // MARK: - Container Building

    private static func buildFtyp() -> Data {
        var d = Data()
        d.append(UInt32(28).be); d.append("ftyp".ascii)
        d.append("M4A ".ascii); d.append(UInt32(0).be)
        d.append("isom".ascii); d.append("iso2".ascii); d.append("mp41".ascii)
        return d
    }

    private static func buildMoov(frameCount: UInt32, frameSizes: [UInt32], mdatDataOffset: UInt32) -> Data {
        let duration = frameCount * samplesPerFrame
        let mvhd = buildMvhd(duration: duration)
        let trak = buildTrak(duration: duration, frameCount: frameCount, frameSizes: frameSizes, mdatDataOffset: mdatDataOffset)
        var d = Data()
        d.append(UInt32(8 + mvhd.count + trak.count).be); d.append("moov".ascii)
        d.append(mvhd); d.append(trak)
        return d
    }

    private static func buildMvhd(duration: UInt32) -> Data {
        var d = Data()
        d.append(UInt32(108).be); d.append("mvhd".ascii)
        d.append(Data(count: 4))
        let now = UInt32(Date().timeIntervalSince1970 + 2082844800)
        d.append(now.be); d.append(now.be)
        d.append(sampleRate.be); d.append(duration.be)
        d.append(UInt32(0x00010000).be) // rate
        d.append(UInt16(0x0100).be16)   // volume
        d.append(Data(count: 10))
        for m: UInt32 in [0x00010000,0,0,0,0x00010000,0,0,0,0x40000000] { d.append(m.be) }
        d.append(Data(count: 24))
        d.append(UInt32(2).be)
        return d
    }

    private static func buildTrak(duration: UInt32, frameCount: UInt32, frameSizes: [UInt32], mdatDataOffset: UInt32) -> Data {
        let tkhd = buildTkhd(duration: duration)
        let mdia = buildMdia(duration: duration, frameCount: frameCount, frameSizes: frameSizes, mdatDataOffset: mdatDataOffset)
        var d = Data()
        d.append(UInt32(8 + tkhd.count + mdia.count).be); d.append("trak".ascii)
        d.append(tkhd); d.append(mdia)
        return d
    }

    private static func buildTkhd(duration: UInt32) -> Data {
        var d = Data()
        d.append(UInt32(92).be); d.append("tkhd".ascii)
        d.append(contentsOf: [0,0,0,3])
        let now = UInt32(Date().timeIntervalSince1970 + 2082844800)
        d.append(now.be); d.append(now.be)
        d.append(UInt32(1).be); d.append(Data(count: 4))
        d.append(duration.be); d.append(Data(count: 8))
        d.append(UInt16(0).be16); d.append(UInt16(0).be16)
        d.append(UInt16(0x0100).be16); d.append(Data(count: 2))
        for m: UInt32 in [0x00010000,0,0,0,0x00010000,0,0,0,0x40000000] { d.append(m.be) }
        d.append(Data(count: 8))
        return d
    }

    private static func buildMdia(duration: UInt32, frameCount: UInt32, frameSizes: [UInt32], mdatDataOffset: UInt32) -> Data {
        var mdhd = Data()
        mdhd.append(UInt32(32).be); mdhd.append("mdhd".ascii)
        mdhd.append(Data(count: 4))
        let now = UInt32(Date().timeIntervalSince1970 + 2082844800)
        mdhd.append(now.be); mdhd.append(now.be)
        mdhd.append(sampleRate.be); mdhd.append(duration.be)
        mdhd.append(UInt16(0x55C4).be16); mdhd.append(UInt16(0).be16)

        var hdlr = Data()
        hdlr.append(UInt32(33).be); hdlr.append("hdlr".ascii)
        hdlr.append(Data(count: 4)); hdlr.append(Data(count: 4))
        hdlr.append("soun".ascii); hdlr.append(Data(count: 12)); hdlr.append(0)

        let minf = buildMinf(frameCount: frameCount, frameSizes: frameSizes, mdatDataOffset: mdatDataOffset)

        var d = Data()
        d.append(UInt32(8 + mdhd.count + hdlr.count + minf.count).be); d.append("mdia".ascii)
        d.append(mdhd); d.append(hdlr); d.append(minf)
        return d
    }

    private static func buildMinf(frameCount: UInt32, frameSizes: [UInt32], mdatDataOffset: UInt32) -> Data {
        var smhd = Data()
        smhd.append(UInt32(16).be); smhd.append("smhd".ascii); smhd.append(Data(count: 8))

        var dref = Data()
        dref.append(UInt32(28).be); dref.append("dref".ascii); dref.append(Data(count: 4))
        dref.append(UInt32(1).be)
        dref.append(UInt32(12).be); dref.append("url ".ascii); dref.append(contentsOf: [0,0,0,1])
        var dinf = Data()
        dinf.append(UInt32(8 + dref.count).be); dinf.append("dinf".ascii); dinf.append(dref)

        let stbl = buildStbl(frameCount: frameCount, frameSizes: frameSizes, mdatDataOffset: mdatDataOffset)

        var d = Data()
        d.append(UInt32(8 + smhd.count + dinf.count + stbl.count).be); d.append("minf".ascii)
        d.append(smhd); d.append(dinf); d.append(stbl)
        return d
    }

    private static func buildStbl(frameCount: UInt32, frameSizes: [UInt32], mdatDataOffset: UInt32) -> Data {
        let stsd = buildStsd()

        var stts = Data()
        stts.append(UInt32(24).be); stts.append("stts".ascii); stts.append(Data(count: 4))
        stts.append(UInt32(1).be); stts.append(frameCount.be); stts.append(samplesPerFrame.be)

        var stsc = Data()
        stsc.append(UInt32(28).be); stsc.append("stsc".ascii); stsc.append(Data(count: 4))
        stsc.append(UInt32(1).be); stsc.append(UInt32(1).be); stsc.append(frameCount.be); stsc.append(UInt32(1).be)

        // stsz: per-sample size table
        var stsz = Data()
        let stszSize = UInt32(20 + frameSizes.count * 4)
        stsz.append(stszSize.be); stsz.append("stsz".ascii); stsz.append(Data(count: 4))
        stsz.append(UInt32(0).be) // sample_size = 0 → per-sample table
        stsz.append(frameCount.be)
        for size in frameSizes {
            stsz.append(size.be)
        }

        var stco = Data()
        stco.append(UInt32(20).be); stco.append("stco".ascii); stco.append(Data(count: 4))
        stco.append(UInt32(1).be); stco.append(mdatDataOffset.be)

        var d = Data()
        d.append(UInt32(8 + stsd.count + stts.count + stsc.count + stsz.count + stco.count).be)
        d.append("stbl".ascii)
        d.append(stsd); d.append(stts); d.append(stsc); d.append(stsz); d.append(stco)
        return d
    }

    private static func buildStsd() -> Data {
        var esds = Data()
        esds.append(UInt32(39).be); esds.append("esds".ascii); esds.append(Data(count: 4))
        esds.append(0x03); esds.append(0x19)
        esds.append(contentsOf: [0x00, 0x00, 0x00])
        esds.append(0x04); esds.append(0x11)
        esds.append(0x40); esds.append(0x15)
        esds.append(contentsOf: [0x00, 0x00, 0x00])
        esds.append(contentsOf: [0x00, 0x00, 0xBB, 0x80])
        esds.append(contentsOf: [0x00, 0x00, 0xBB, 0x80])
        esds.append(0x05); esds.append(0x02)
        esds.append(contentsOf: [0x14, 0x08]) // AAC-LC, 16kHz, mono
        esds.append(0x06); esds.append(0x01); esds.append(0x02)

        var mp4a = Data()
        mp4a.append(UInt32(36 + esds.count).be); mp4a.append("mp4a".ascii)
        mp4a.append(Data(count: 6)); mp4a.append(UInt16(1).be16)
        mp4a.append(Data(count: 8))
        mp4a.append(UInt16(channels).be16); mp4a.append(UInt16(16).be16)
        mp4a.append(Data(count: 4))
        mp4a.append(UInt32(sampleRate << 16).be)
        mp4a.append(esds)

        var d = Data()
        d.append(UInt32(16 + mp4a.count).be); d.append("stsd".ascii)
        d.append(Data(count: 4)); d.append(UInt32(1).be); d.append(mp4a)
        return d
    }
}

// MARK: - Helpers

private extension UInt32 {
    var be: Data {
        var v = self.bigEndian
        return Data(bytes: &v, count: 4)
    }
}

private extension UInt16 {
    var be16: Data {
        var v = self.bigEndian
        return Data(bytes: &v, count: 2)
    }
}

private extension String {
    var ascii: Data { self.data(using: .ascii)! }
}
