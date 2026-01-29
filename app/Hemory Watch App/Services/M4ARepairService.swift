//
//  M4ARepairService.swift
//  Hemory Watch App
//
//  修复损坏的 M4A 文件（缺少 moov atom）
//  用于恢复 force-kill 时中断的录音
//

import Foundation
import AVFoundation

class M4ARepairService {
    
    // 录音固定参数
    static let sampleRate: UInt32 = 16000
    static let channels: UInt32 = 1
    static let samplesPerFrame: UInt32 = 1024
    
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
    
    /// 检查文件是否需要修复（有 mdat 但缺少 moov）
    static func needsRepair(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return false
        }
        
        let atoms = parseTopLevelAtoms(data)
        let hasMdat = atoms.contains { $0.type == "mdat" }
        let hasMoov = atoms.contains { $0.type == "moov" }
        
        return hasMdat && !hasMoov
    }
    
    /// 修复损坏的 M4A 文件
    /// - Parameter url: 损坏文件的 URL
    /// - Returns: 修复后的文件 URL，失败返回 nil
    static func repair(_ url: URL) -> URL? {
        print("🔧 [M4ARepair] Starting repair for: \(url.lastPathComponent)")
        
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            print("❌ [M4ARepair] Cannot read file")
            return nil
        }
        
        // 1. 解析 atoms
        let atoms = parseTopLevelAtoms(data)
        
        guard let ftypAtom = atoms.first(where: { $0.type == "ftyp" }) else {
            print("❌ [M4ARepair] No ftyp atom found")
            return nil
        }
        
        guard let mdatAtom = atoms.first(where: { $0.type == "mdat" }) else {
            print("❌ [M4ARepair] No mdat atom found")
            return nil
        }
        
        if atoms.contains(where: { $0.type == "moov" }) {
            print("ℹ️ [M4ARepair] File already has moov atom, no repair needed")
            return url
        }
        
        print("🔧 [M4ARepair] ftyp: offset=\(ftypAtom.offset), size=\(ftypAtom.size)")
        print("🔧 [M4ARepair] mdat: offset=\(mdatAtom.offset), size=\(mdatAtom.size)")
        
        // 2. 扫描 AAC 帧
        let mdatDataOffset = mdatAtom.offset + 8  // 跳过 size(4) + type(4)
        let mdatDataSize = mdatAtom.size - 8
        
        guard mdatDataOffset + mdatDataSize <= data.count else {
            print("❌ [M4ARepair] mdat data exceeds file size")
            return nil
        }
        
        let mdatData = data.subdata(in: Int(mdatDataOffset)..<Int(mdatDataOffset + mdatDataSize))
        let frameSizes = scanAACFrames(mdatData)
        
        if frameSizes.isEmpty {
            print("❌ [M4ARepair] No AAC frames found")
            return nil
        }
        
        print("🔧 [M4ARepair] Found \(frameSizes.count) AAC frames")
        
        // 3. 准备写入数据
        // 获取 ftyp 数据
        let ftypData = data.subdata(in: Int(ftypAtom.offset)..<Int(ftypAtom.offset + ftypAtom.size))
        
        // 重建 mdat：需要修复 size 字段（原始可能是 0）
        // mdat header: size(4) + type(4) + data
        // 使用已计算的 mdatDataOffset 和 mdatDataSize
        let mdatPayload = data.subdata(in: Int(mdatDataOffset)..<Int(mdatDataOffset + mdatDataSize))
        
        var mdatFullData = Data()
        let correctMdatSize = UInt32(8 + mdatPayload.count)
        mdatFullData.append(correctMdatSize.bigEndianData)
        mdatFullData.append("mdat".data(using: .ascii)!)
        mdatFullData.append(mdatPayload)
        
        // 计算新文件中 mdat 数据的偏移量
        // 新布局：ftyp + mdat + moov
        // mdat 数据偏移 = ftyp.size + 8 (mdat header)
        let newMdatDataOffset = UInt32(ftypData.count + 8)
        
        // 4. 构建 moov atom（使用新的 mdat 偏移）
        let moovData = buildMoovAtom(
            frameSizes: frameSizes,
            mdatOffset: newMdatDataOffset
        )
        
        // 5. 写入修复后的文件
        let repairedURL = url.deletingLastPathComponent()
            .appendingPathComponent("repaired_\(url.lastPathComponent)")
        
        var repairedData = Data()
        repairedData.append(ftypData)
        repairedData.append(mdatFullData)
        repairedData.append(moovData)
        
        print("🔧 [M4ARepair] New file layout: ftyp=\(ftypData.count), mdat=\(mdatFullData.count), moov=\(moovData.count)")
        
        do {
            try repairedData.write(to: repairedURL)
            print("🔧 [M4ARepair] Wrote repaired file: \(repairedURL.lastPathComponent)")
        } catch {
            print("❌ [M4ARepair] Failed to write repaired file: \(error)")
            return nil
        }
        
        // 5. 验证修复后的文件
        if isPlayable(repairedURL) {
            print("✅ [M4ARepair] Repair successful, file is playable")
            
            // 替换原文件
            do {
                try FileManager.default.removeItem(at: url)
                try FileManager.default.moveItem(at: repairedURL, to: url)
                print("✅ [M4ARepair] Replaced original file")
                return url
            } catch {
                print("⚠️ [M4ARepair] Failed to replace original: \(error)")
                return repairedURL
            }
        } else {
            print("❌ [M4ARepair] Repaired file is not playable")
            try? FileManager.default.removeItem(at: repairedURL)
            return nil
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
            let type = String(data: typeBytes, encoding: .ascii) ?? "????"
            
            // size=0 在 M4A 规范中表示该 atom 延伸到文件末尾
            // 这在 AVAudioRecorder 被强制中断时很常见（mdat 头的 size 未被更新）
            if size == 0 {
                size = UInt64(data.count) - offset
                print("🔧 [M4ARepair] Atom '\(type)' has size=0, extending to EOF: \(size) bytes")
            }
            
            // size=1 表示使用 64-bit extended size（跳过这种情况）
            if size == 1 {
                print("⚠️ [M4ARepair] Atom '\(type)' uses 64-bit extended size, skipping")
                break
            }
            
            // 最小有效 atom 大小是 8 (size + type)
            if size < 8 {
                print("⚠️ [M4ARepair] Invalid atom size \(size) at offset \(offset)")
                break
            }
            
            atoms.append(Atom(type: type, offset: offset, size: size))
            
            // 如果这个 atom 延伸到文件末尾，停止解析
            if offset + size >= data.count {
                break
            }
            
            offset += size
        }
        
        return atoms
    }
    
    // MARK: - AAC Frame Scanning
    
    private static func scanAACFrames(_ data: Data) -> [UInt32] {
        var frameSizes: [UInt32] = []
        var offset = 0
        
        // AAC-LC 在 M4A 中没有 ADTS header，需要通过帧长度推断
        // 平均帧大小约为 bitrate / 8 / (sampleRate / samplesPerFrame)
        // 48000 / 8 / (16000 / 1024) ≈ 384 bytes
        
        let averageFrameSize = 384
        let minFrameSize = 100
        let maxFrameSize = 800
        
        while offset < data.count {
            // 尝试找到有效的帧边界
            // AAC 帧没有固定的同步字，但我们可以通过尝试解码来验证
            
            var frameSize = averageFrameSize
            
            // 简单策略：使用固定估算大小
            // 更精确的方法需要解析 ADTS 或使用参考文件
            if offset + frameSize > data.count {
                frameSize = data.count - offset
            }
            
            if frameSize >= minFrameSize {
                frameSizes.append(UInt32(frameSize))
            }
            
            offset += frameSize
        }
        
        // 如果帧数太少，尝试更小的帧大小
        if frameSizes.count < 10 && data.count > 1000 {
            frameSizes.removeAll()
            offset = 0
            let smallerFrameSize = max(minFrameSize, data.count / 100)
            
            while offset < data.count {
                var frameSize = smallerFrameSize
                if offset + frameSize > data.count {
                    frameSize = data.count - offset
                }
                if frameSize >= minFrameSize {
                    frameSizes.append(UInt32(frameSize))
                }
                offset += frameSize
            }
        }
        
        return frameSizes
    }
    
    // MARK: - Moov Building
    
    private static func buildMoovAtom(frameSizes: [UInt32], mdatOffset: UInt32) -> Data {
        let totalSamples = UInt32(frameSizes.count) * samplesPerFrame
        let duration = totalSamples
        
        // 构建各个子 atom
        let mvhd = buildMvhdAtom(duration: duration)
        let trak = buildTrakAtom(duration: duration, frameSizes: frameSizes, mdatOffset: mdatOffset)
        
        // moov = size(4) + "moov"(4) + mvhd + trak
        var moov = Data()
        let moovSize = UInt32(8 + mvhd.count + trak.count)
        moov.append(moovSize.bigEndianData)
        moov.append("moov".data(using: .ascii)!)
        moov.append(mvhd)
        moov.append(trak)
        
        return moov
    }
    
    private static func buildMvhdAtom(duration: UInt32) -> Data {
        var data = Data()
        
        // size (placeholder, will be updated)
        let size: UInt32 = 108
        data.append(size.bigEndianData)
        
        // type
        data.append("mvhd".data(using: .ascii)!)
        
        // version (1 byte) + flags (3 bytes)
        data.append(contentsOf: [0, 0, 0, 0])
        
        // creation_time (4 bytes)
        let now = UInt32(Date().timeIntervalSince1970 + 2082844800) // Mac epoch
        data.append(now.bigEndianData)
        
        // modification_time (4 bytes)
        data.append(now.bigEndianData)
        
        // timescale (4 bytes)
        data.append(sampleRate.bigEndianData)
        
        // duration (4 bytes)
        data.append(duration.bigEndianData)
        
        // preferred_rate (4 bytes) = 1.0
        data.append(UInt32(0x00010000).bigEndianData)
        
        // preferred_volume (2 bytes) = 1.0
        data.append(UInt16(0x0100).bigEndianData)
        
        // reserved (10 bytes)
        data.append(Data(count: 10))
        
        // matrix (36 bytes) - identity matrix
        let matrix: [UInt32] = [0x00010000, 0, 0, 0, 0x00010000, 0, 0, 0, 0x40000000]
        for m in matrix {
            data.append(m.bigEndianData)
        }
        
        // pre_defined (24 bytes)
        data.append(Data(count: 24))
        
        // next_track_id (4 bytes)
        data.append(UInt32(2).bigEndianData)
        
        return data
    }
    
    private static func buildTrakAtom(duration: UInt32, frameSizes: [UInt32], mdatOffset: UInt32) -> Data {
        let tkhd = buildTkhdAtom(duration: duration)
        let mdia = buildMdiaAtom(duration: duration, frameSizes: frameSizes, mdatOffset: mdatOffset)
        
        var trak = Data()
        let size = UInt32(8 + tkhd.count + mdia.count)
        trak.append(size.bigEndianData)
        trak.append("trak".data(using: .ascii)!)
        trak.append(tkhd)
        trak.append(mdia)
        
        return trak
    }
    
    private static func buildTkhdAtom(duration: UInt32) -> Data {
        var data = Data()
        
        let size: UInt32 = 92
        data.append(size.bigEndianData)
        data.append("tkhd".data(using: .ascii)!)
        
        // version + flags (track enabled)
        data.append(contentsOf: [0, 0, 0, 3])
        
        // creation_time
        let now = UInt32(Date().timeIntervalSince1970 + 2082844800)
        data.append(now.bigEndianData)
        
        // modification_time
        data.append(now.bigEndianData)
        
        // track_id
        data.append(UInt32(1).bigEndianData)
        
        // reserved
        data.append(Data(count: 4))
        
        // duration
        data.append(duration.bigEndianData)
        
        // reserved
        data.append(Data(count: 8))
        
        // layer
        data.append(UInt16(0).bigEndianData)
        
        // alternate_group
        data.append(UInt16(0).bigEndianData)
        
        // volume (audio = 1.0)
        data.append(UInt16(0x0100).bigEndianData)
        
        // reserved
        data.append(Data(count: 2))
        
        // matrix (36 bytes)
        let matrix: [UInt32] = [0x00010000, 0, 0, 0, 0x00010000, 0, 0, 0, 0x40000000]
        for m in matrix {
            data.append(m.bigEndianData)
        }
        
        // width, height (0 for audio)
        data.append(Data(count: 8))
        
        return data
    }
    
    private static func buildMdiaAtom(duration: UInt32, frameSizes: [UInt32], mdatOffset: UInt32) -> Data {
        let mdhd = buildMdhdAtom(duration: duration)
        let hdlr = buildHdlrAtom()
        let minf = buildMinfAtom(frameSizes: frameSizes, mdatOffset: mdatOffset)
        
        var mdia = Data()
        let size = UInt32(8 + mdhd.count + hdlr.count + minf.count)
        mdia.append(size.bigEndianData)
        mdia.append("mdia".data(using: .ascii)!)
        mdia.append(mdhd)
        mdia.append(hdlr)
        mdia.append(minf)
        
        return mdia
    }
    
    private static func buildMdhdAtom(duration: UInt32) -> Data {
        var data = Data()
        
        let size: UInt32 = 32
        data.append(size.bigEndianData)
        data.append("mdhd".data(using: .ascii)!)
        
        // version + flags
        data.append(contentsOf: [0, 0, 0, 0])
        
        // creation_time
        let now = UInt32(Date().timeIntervalSince1970 + 2082844800)
        data.append(now.bigEndianData)
        
        // modification_time
        data.append(now.bigEndianData)
        
        // timescale
        data.append(sampleRate.bigEndianData)
        
        // duration
        data.append(duration.bigEndianData)
        
        // language (undetermined)
        data.append(UInt16(0x55C4).bigEndianData)
        
        // quality
        data.append(UInt16(0).bigEndianData)
        
        return data
    }
    
    private static func buildHdlrAtom() -> Data {
        var data = Data()
        
        let size: UInt32 = 33
        data.append(size.bigEndianData)
        data.append("hdlr".data(using: .ascii)!)
        
        // version + flags
        data.append(contentsOf: [0, 0, 0, 0])
        
        // pre_defined
        data.append(Data(count: 4))
        
        // handler_type
        data.append("soun".data(using: .ascii)!)
        
        // reserved
        data.append(Data(count: 12))
        
        // name (null-terminated)
        data.append(0)
        
        return data
    }
    
    private static func buildMinfAtom(frameSizes: [UInt32], mdatOffset: UInt32) -> Data {
        let smhd = buildSmhdAtom()
        let dinf = buildDinfAtom()
        let stbl = buildStblAtom(frameSizes: frameSizes, mdatOffset: mdatOffset)
        
        var minf = Data()
        let size = UInt32(8 + smhd.count + dinf.count + stbl.count)
        minf.append(size.bigEndianData)
        minf.append("minf".data(using: .ascii)!)
        minf.append(smhd)
        minf.append(dinf)
        minf.append(stbl)
        
        return minf
    }
    
    private static func buildSmhdAtom() -> Data {
        var data = Data()
        
        let size: UInt32 = 16
        data.append(size.bigEndianData)
        data.append("smhd".data(using: .ascii)!)
        
        // version + flags
        data.append(contentsOf: [0, 0, 0, 0])
        
        // balance + reserved
        data.append(Data(count: 4))
        
        return data
    }
    
    private static func buildDinfAtom() -> Data {
        var dref = Data()
        dref.append(UInt32(28).bigEndianData)
        dref.append("dref".data(using: .ascii)!)
        dref.append(contentsOf: [0, 0, 0, 0]) // version + flags
        dref.append(UInt32(1).bigEndianData) // entry count
        
        // url entry
        dref.append(UInt32(12).bigEndianData)
        dref.append("url ".data(using: .ascii)!)
        dref.append(contentsOf: [0, 0, 0, 1]) // flags = self-contained
        
        var dinf = Data()
        dinf.append(UInt32(8 + dref.count).bigEndianData)
        dinf.append("dinf".data(using: .ascii)!)
        dinf.append(dref)
        
        return dinf
    }
    
    private static func buildStblAtom(frameSizes: [UInt32], mdatOffset: UInt32) -> Data {
        let stsd = buildStsdAtom()
        let stts = buildSttsAtom(sampleCount: UInt32(frameSizes.count))
        let stsc = buildStscAtom(sampleCount: UInt32(frameSizes.count))
        let stsz = buildStszAtom(frameSizes: frameSizes)
        let stco = buildStcoAtom(offset: mdatOffset)
        
        var stbl = Data()
        let size = UInt32(8 + stsd.count + stts.count + stsc.count + stsz.count + stco.count)
        stbl.append(size.bigEndianData)
        stbl.append("stbl".data(using: .ascii)!)
        stbl.append(stsd)
        stbl.append(stts)
        stbl.append(stsc)
        stbl.append(stsz)
        stbl.append(stco)
        
        return stbl
    }
    
    private static func buildStsdAtom() -> Data {
        // Build mp4a atom with esds
        var mp4a = Data()
        
        // esds (Elementary Stream Descriptor)
        var esds = Data()
        esds.append(UInt32(39).bigEndianData) // size
        esds.append("esds".data(using: .ascii)!)
        esds.append(contentsOf: [0, 0, 0, 0]) // version + flags
        
        // ES_Descriptor
        esds.append(0x03) // ES_DescrTag
        esds.append(0x19) // length
        esds.append(contentsOf: [0x00, 0x00]) // ES_ID
        esds.append(0x00) // flags
        
        // DecoderConfigDescriptor
        esds.append(0x04) // DecoderConfigDescrTag
        esds.append(0x11) // length
        esds.append(0x40) // objectTypeId (AAC)
        esds.append(0x15) // streamType (audio) + upstream + reserved
        esds.append(contentsOf: [0x00, 0x00, 0x00]) // bufferSizeDB
        esds.append(contentsOf: [0x00, 0x00, 0xBB, 0x80]) // maxBitrate (48000)
        esds.append(contentsOf: [0x00, 0x00, 0xBB, 0x80]) // avgBitrate (48000)
        
        // DecoderSpecificInfo (AudioSpecificConfig)
        esds.append(0x05) // DecSpecificInfoTag
        esds.append(0x02) // length
        // AAC-LC, 16kHz, mono: 0x1408
        // audioObjectType=2 (AAC-LC), samplingFrequencyIndex=8 (16kHz), channelConfiguration=1
        esds.append(contentsOf: [0x14, 0x08])
        
        // SLConfigDescriptor
        esds.append(0x06) // SLConfigDescrTag
        esds.append(0x01) // length
        esds.append(0x02) // predefined
        
        // mp4a atom
        let mp4aSize: UInt32 = UInt32(36 + esds.count)
        mp4a.append(mp4aSize.bigEndianData)
        mp4a.append("mp4a".data(using: .ascii)!)
        mp4a.append(Data(count: 6)) // reserved
        mp4a.append(UInt16(1).bigEndianData) // data_reference_index
        mp4a.append(Data(count: 8)) // reserved
        mp4a.append(UInt16(channels).bigEndianData) // channel_count
        mp4a.append(UInt16(16).bigEndianData) // sample_size
        mp4a.append(Data(count: 4)) // pre_defined + reserved
        mp4a.append(UInt32(sampleRate << 16).bigEndianData) // sample_rate (16.16 fixed)
        mp4a.append(esds)
        
        // stsd atom
        var stsd = Data()
        let stsdSize = UInt32(16 + mp4a.count)
        stsd.append(stsdSize.bigEndianData)
        stsd.append("stsd".data(using: .ascii)!)
        stsd.append(contentsOf: [0, 0, 0, 0]) // version + flags
        stsd.append(UInt32(1).bigEndianData) // entry_count
        stsd.append(mp4a)
        
        return stsd
    }
    
    private static func buildSttsAtom(sampleCount: UInt32) -> Data {
        var data = Data()
        
        let size: UInt32 = 24
        data.append(size.bigEndianData)
        data.append("stts".data(using: .ascii)!)
        data.append(contentsOf: [0, 0, 0, 0]) // version + flags
        data.append(UInt32(1).bigEndianData) // entry_count
        data.append(sampleCount.bigEndianData) // sample_count
        data.append(samplesPerFrame.bigEndianData) // sample_delta
        
        return data
    }
    
    private static func buildStscAtom(sampleCount: UInt32) -> Data {
        var data = Data()
        
        let size: UInt32 = 28
        data.append(size.bigEndianData)
        data.append("stsc".data(using: .ascii)!)
        data.append(contentsOf: [0, 0, 0, 0]) // version + flags
        data.append(UInt32(1).bigEndianData) // entry_count
        data.append(UInt32(1).bigEndianData) // first_chunk
        data.append(sampleCount.bigEndianData) // samples_per_chunk
        data.append(UInt32(1).bigEndianData) // sample_description_index
        
        return data
    }
    
    private static func buildStszAtom(frameSizes: [UInt32]) -> Data {
        var data = Data()
        
        let size = UInt32(20 + frameSizes.count * 4)
        data.append(size.bigEndianData)
        data.append("stsz".data(using: .ascii)!)
        data.append(contentsOf: [0, 0, 0, 0]) // version + flags
        data.append(UInt32(0).bigEndianData) // sample_size (0 = variable)
        data.append(UInt32(frameSizes.count).bigEndianData) // sample_count
        
        for frameSize in frameSizes {
            data.append(frameSize.bigEndianData)
        }
        
        return data
    }
    
    private static func buildStcoAtom(offset: UInt32) -> Data {
        var data = Data()
        
        let size: UInt32 = 20
        data.append(size.bigEndianData)
        data.append("stco".data(using: .ascii)!)
        data.append(contentsOf: [0, 0, 0, 0]) // version + flags
        data.append(UInt32(1).bigEndianData) // entry_count
        data.append(offset.bigEndianData) // chunk_offset
        
        return data
    }
}

// MARK: - Extensions

extension UInt32 {
    var bigEndianData: Data {
        var value = self.bigEndian
        return Data(bytes: &value, count: 4)
    }
}

extension UInt16 {
    var bigEndianData: Data {
        var value = self.bigEndian
        return Data(bytes: &value, count: 2)
    }
}
