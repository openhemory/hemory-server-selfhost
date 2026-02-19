//
//  M4ARepairService.swift
//  Hemory Watch App
//
//  修复损坏的 M4A 文件（缺少 moov atom）
//  用于恢复 force-kill 时中断的录音
//
//  修复策略：
//  1. 先尝试 ADTS 方式（如果数据已是 ADTS 格式）
//  2. 再尝试手动构建 moov（constant sample_size 模式）
//  3. 修复后验证可播放性，不可播放则丢弃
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
            print("🔧 [M4ARepair] needsRepair: cannot read file")
            return false
        }
        if data.count < 100 {
            print("🔧 [M4ARepair] needsRepair: file too small (\(data.count) bytes)")
            return false
        }
        let atoms = parseTopLevelAtoms(data)
        let types = atoms.map { $0.type }
        print("🔧 [M4ARepair] needsRepair: \(data.count) bytes, atoms: \(types.joined(separator: ", "))")

        let hasMdat = types.contains("mdat")
        let hasMoov = types.contains("moov")
        let hasFtyp = types.contains("ftyp")

        if hasMdat && !hasMoov { return true }
        if hasFtyp && !hasMdat && !hasMoov && atoms.count == 1 {
            if data.count > Int(atoms[0].size) + 1000 { return true }
        }
        if !hasFtyp && !hasMdat && !hasMoov && data.count > 1000 { return true }

        print("🔧 [M4ARepair] needsRepair: no repair needed")
        return false
    }

    /// 修复损坏的 M4A 文件
    static func repair(_ url: URL) -> URL? {
        print("🔧 [M4ARepair] Repairing: \(url.lastPathComponent)")
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            print("❌ [M4ARepair] Cannot read file")
            return nil
        }
        let atoms = parseTopLevelAtoms(data)
        if atoms.contains(where: { $0.type == "moov" }) {
            print("ℹ️ [M4ARepair] Already has moov, skipping")
            return url
        }

        let rawAAC = extractRawAAC(from: data, atoms: atoms)
        guard rawAAC.count > 100 else {
            print("❌ [M4ARepair] Raw AAC too small: \(rawAAC.count) bytes")
            return nil
        }
        print("🔧 [M4ARepair] Extracted \(rawAAC.count) bytes raw AAC")

        let repairedURL = url.deletingLastPathComponent()
            .appendingPathComponent("repaired_\(url.lastPathComponent)")

        // 策略1: 如果数据是 ADTS 格式，用 AVAudioFile 转码
        if repairViaADTS(rawAAC: rawAAC, outputURL: repairedURL), isPlayable(repairedURL) {
            print("✅ [M4ARepair] ADTS repair successful")
            return replaceOriginal(url: url, repairedURL: repairedURL)
        }
        try? FileManager.default.removeItem(at: repairedURL)

        // 策略2: 手动构建 moov atom
        if repairViaManualMoov(rawAAC: rawAAC, atoms: atoms, originalData: data, outputURL: repairedURL),
           isPlayable(repairedURL) {
            print("✅ [M4ARepair] Manual moov repair successful")
            return replaceOriginal(url: url, repairedURL: repairedURL)
        }

        print("❌ [M4ARepair] All repair methods failed, discarding")
        try? FileManager.default.removeItem(at: repairedURL)
        return nil
    }

    // MARK: - Repair Strategies

    private static func repairViaADTS(rawAAC: Data, outputURL: URL) -> Bool {
        guard rawAAC.count > 2, rawAAC[0] == 0xFF, (rawAAC[1] & 0xF0) == 0xF0 else {
            return false
        }
        print("🔧 [M4ARepair] Data is ADTS format, converting via AVAudioFile")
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
            return true
        } catch {
            print("❌ [M4ARepair] ADTS convert error: \(error)")
            return false
        }
    }

    private static func repairViaManualMoov(rawAAC: Data, atoms: [Atom], originalData: Data, outputURL: URL) -> Bool {
        let ftyp: Data
        if let a = atoms.first(where: { $0.type == "ftyp" }) {
            ftyp = originalData.subdata(in: Int(a.offset)..<Int(a.offset + a.size))
        } else {
            ftyp = buildFtyp()
        }

        var mdat = Data()
        mdat.append(UInt32(8 + rawAAC.count).be)
        mdat.append("mdat".data(using: .ascii)!)
        mdat.append(rawAAC)

        let avgFrameBytes = Double(bitRate) / 8.0 / (Double(sampleRate) / Double(samplesPerFrame))
        let frameCount = max(1, UInt32(Double(rawAAC.count) / avgFrameBytes))
        let constFrameSize = UInt32(rawAAC.count) / frameCount
        let mdatDataOffset = UInt32(ftyp.count + 8)

        let moov = buildMoov(frameCount: frameCount, constFrameSize: constFrameSize, mdatDataOffset: mdatDataOffset)

        var out = Data()
        out.append(ftyp)
        out.append(mdat)
        out.append(moov)
        do {
            try out.write(to: outputURL)
            return true
        } catch {
            print("❌ [M4ARepair] Write failed: \(error)")
            return false
        }
    }

    private static func replaceOriginal(url: URL, repairedURL: URL) -> URL? {
        do {
            try FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: repairedURL, to: url)
            print("✅ [M4ARepair] Replaced original")
            return url
        } catch {
            print("⚠️ [M4ARepair] Replace failed: \(error)")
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

    private static func buildMoov(frameCount: UInt32, constFrameSize: UInt32, mdatDataOffset: UInt32) -> Data {
        let duration = frameCount * samplesPerFrame
        let mvhd = buildMvhd(duration: duration)
        let trak = buildTrak(duration: duration, frameCount: frameCount, constFrameSize: constFrameSize, mdatDataOffset: mdatDataOffset)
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

    private static func buildTrak(duration: UInt32, frameCount: UInt32, constFrameSize: UInt32, mdatDataOffset: UInt32) -> Data {
        let tkhd = buildTkhd(duration: duration)
        let mdia = buildMdia(duration: duration, frameCount: frameCount, constFrameSize: constFrameSize, mdatDataOffset: mdatDataOffset)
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

    private static func buildMdia(duration: UInt32, frameCount: UInt32, constFrameSize: UInt32, mdatDataOffset: UInt32) -> Data {
        // mdhd
        var mdhd = Data()
        mdhd.append(UInt32(32).be); mdhd.append("mdhd".ascii)
        mdhd.append(Data(count: 4))
        let now = UInt32(Date().timeIntervalSince1970 + 2082844800)
        mdhd.append(now.be); mdhd.append(now.be)
        mdhd.append(sampleRate.be); mdhd.append(duration.be)
        mdhd.append(UInt16(0x55C4).be16); mdhd.append(UInt16(0).be16)

        // hdlr
        var hdlr = Data()
        hdlr.append(UInt32(33).be); hdlr.append("hdlr".ascii)
        hdlr.append(Data(count: 4)); hdlr.append(Data(count: 4))
        hdlr.append("soun".ascii); hdlr.append(Data(count: 12)); hdlr.append(0)

        let minf = buildMinf(frameCount: frameCount, constFrameSize: constFrameSize, mdatDataOffset: mdatDataOffset)

        var d = Data()
        d.append(UInt32(8 + mdhd.count + hdlr.count + minf.count).be); d.append("mdia".ascii)
        d.append(mdhd); d.append(hdlr); d.append(minf)
        return d
    }

    private static func buildMinf(frameCount: UInt32, constFrameSize: UInt32, mdatDataOffset: UInt32) -> Data {
        // smhd
        var smhd = Data()
        smhd.append(UInt32(16).be); smhd.append("smhd".ascii); smhd.append(Data(count: 8))

        // dinf > dref
        var dref = Data()
        dref.append(UInt32(28).be); dref.append("dref".ascii); dref.append(Data(count: 4))
        dref.append(UInt32(1).be)
        dref.append(UInt32(12).be); dref.append("url ".ascii); dref.append(contentsOf: [0,0,0,1])
        var dinf = Data()
        dinf.append(UInt32(8 + dref.count).be); dinf.append("dinf".ascii); dinf.append(dref)

        let stbl = buildStbl(frameCount: frameCount, constFrameSize: constFrameSize, mdatDataOffset: mdatDataOffset)

        var d = Data()
        d.append(UInt32(8 + smhd.count + dinf.count + stbl.count).be); d.append("minf".ascii)
        d.append(smhd); d.append(dinf); d.append(stbl)
        return d
    }

    private static func buildStbl(frameCount: UInt32, constFrameSize: UInt32, mdatDataOffset: UInt32) -> Data {
        let stsd = buildStsd()

        var stts = Data()
        stts.append(UInt32(24).be); stts.append("stts".ascii); stts.append(Data(count: 4))
        stts.append(UInt32(1).be); stts.append(frameCount.be); stts.append(samplesPerFrame.be)

        var stsc = Data()
        stsc.append(UInt32(28).be); stsc.append("stsc".ascii); stsc.append(Data(count: 4))
        stsc.append(UInt32(1).be); stsc.append(UInt32(1).be); stsc.append(frameCount.be); stsc.append(UInt32(1).be)

        // stsz: constant sample_size 模式 — 所有帧大小相同
        var stsz = Data()
        stsz.append(UInt32(20).be); stsz.append("stsz".ascii); stsz.append(Data(count: 4))
        stsz.append(constFrameSize.be); stsz.append(frameCount.be)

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
