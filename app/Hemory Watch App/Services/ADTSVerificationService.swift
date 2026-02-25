//
//  ADTSVerificationService.swift
//  Hemory Watch App
//
//  G0 验证：ADTS 格式产物校验与恢复逻辑
//

import Foundation
import AVFoundation

/// ADTS 帧头结构
struct ADTSFrameHeader {
    let syncword: UInt16           // 0xFFF (12 bits)
    let id: UInt8                  // MPEG version
    let layer: UInt8               // Layer
    let protectionAbsent: Bool     // CRC protection
    let profile: UInt8             // AAC profile
    let samplingFrequencyIndex: UInt8
    let channelConfiguration: UInt8
    let frameLength: Int           // 包含头的总帧长度
    
    var isValid: Bool {
        return syncword == 0xFFF && frameLength >= 7
    }
}

class ADTSVerificationService {
    
    // MARK: - ADTS 帧解析
    
    /// 解析 ADTS 帧头（7 字节）
    static func parseADTSHeader(from data: Data, at offset: Int) -> ADTSFrameHeader? {
        guard offset + 7 <= data.count else { return nil }
        
        let bytes = data.withUnsafeBytes { ptr -> [UInt8] in
            Array(ptr[offset..<(offset + 7)])
        }
        
        // Syncword: 12 bits (0xFFF)
        let syncword = (UInt16(bytes[0]) << 4) | (UInt16(bytes[1]) >> 4)
        guard syncword == 0xFFF else { return nil }
        
        // ID, layer, protection_absent
        let id = (bytes[1] >> 3) & 0x01
        let layer = (bytes[1] >> 1) & 0x03
        let protectionAbsent = (bytes[1] & 0x01) == 1
        
        // Profile, sampling_frequency_index, channel_configuration
        let profile = (bytes[2] >> 6) & 0x03
        let samplingFrequencyIndex = (bytes[2] >> 2) & 0x0F
        let channelConfiguration = ((bytes[2] & 0x01) << 2) | ((bytes[3] >> 6) & 0x03)
        
        // Frame length: 13 bits
        let frameLength = (Int(bytes[3] & 0x03) << 11) |
                         (Int(bytes[4]) << 3) |
                         (Int(bytes[5] & 0xE0) >> 5)
        
        return ADTSFrameHeader(
            syncword: syncword,
            id: id,
            layer: layer,
            protectionAbsent: protectionAbsent,
            profile: profile,
            samplingFrequencyIndex: samplingFrequencyIndex,
            channelConfiguration: channelConfiguration,
            frameLength: frameLength
        )
    }
    
    // MARK: - 完整性校验
    
    /// 校验 ADTS 文件完整性，返回最后一个完整帧的结束位置
    /// - Returns: (lastGoodOffset: 最后完整帧结束位置, frameCount: 完整帧数量)
    static func validateADTSFile(_ fileURL: URL) -> (lastGoodOffset: Int, frameCount: Int)? {
        // Use memory-mapped data to avoid loading entire file into memory
        guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else { return nil }
        return validateADTSData(data)
    }
    
    /// 校验 ADTS 数据完整性
    static func validateADTSData(_ data: Data) -> (lastGoodOffset: Int, frameCount: Int)? {
        var offset = 0
        var lastGoodOffset = 0
        var frameCount = 0
        
        while offset + 7 <= data.count {
            guard let header = parseADTSHeader(from: data, at: offset),
                  header.isValid else {
                break
            }
            
            // 检查帧长度是否超出文件范围
            guard offset + header.frameLength <= data.count else {
                break
            }
            
            offset += header.frameLength
            lastGoodOffset = offset
            frameCount += 1
        }
        
        return (lastGoodOffset: lastGoodOffset, frameCount: frameCount)
    }
    
    // MARK: - 恢复逻辑
    
    /// 恢复损坏的 ADTS 文件（截断尾部不完整帧）
    /// - Returns: 恢复后的文件 URL，如果无需恢复则返回原 URL
    static func recoverADTSFile(_ fileURL: URL) -> URL? {
        // Use memory-mapped data to avoid loading entire file into memory
        guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else { return nil }
        
        guard let result = validateADTSData(data) else {
            LogManager.shared.error(.recording, "ADTS validation failed: \(fileURL.lastPathComponent)")
            return nil
        }
        
        let lastGoodOffset = result.lastGoodOffset
        let frameCount = result.frameCount
        
        // 文件完整，无需恢复
        if lastGoodOffset == data.count {
            LogManager.shared.info(.recording, "ADTS file is complete: \(frameCount) frames, \(data.count) bytes")
            return fileURL
        }
        
        // 没有任何完整帧，无法恢复
        if lastGoodOffset == 0 {
            LogManager.shared.error(.recording, "ADTS file has no valid frames: \(fileURL.lastPathComponent)")
            return nil
        }
        
        // 截断尾部不完整数据
        let truncatedData = data.prefix(lastGoodOffset)
        let lostBytes = data.count - lastGoodOffset
        
        LogManager.shared.warning(.recording, "ADTS file truncated: \(frameCount) frames kept, \(lostBytes) bytes lost")
        
        // 写回原文件
        do {
            try truncatedData.write(to: fileURL, options: .atomic)
            return fileURL
        } catch {
            LogManager.shared.error(.recording, "Failed to write recovered ADTS file: \(error)")
            return nil
        }
    }
    
    // MARK: - G0 验证辅助
    
    /// G0 验证：检查文件是否为有效的 ADTS 格式
    static func isValidADTSFile(_ fileURL: URL) -> Bool {
        guard let result = validateADTSFile(fileURL) else { return false }
        return result.frameCount > 0
    }
    
    /// G0 验证：获取 ADTS 文件统计信息
    static func getADTSFileStats(_ fileURL: URL) -> (frameCount: Int, totalBytes: Int, validBytes: Int, lostBytes: Int)? {
        // Use memory-mapped data to avoid loading entire file into memory
        guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe),
              let result = validateADTSData(data) else {
            return nil
        }
        
        return (
            frameCount: result.frameCount,
            totalBytes: data.count,
            validBytes: result.lastGoodOffset,
            lostBytes: data.count - result.lastGoodOffset
        )
    }
}
