//
//  ADTSVerificationService.swift
//  Hemory
//
//  ADTS 格式产物校验与恢复逻辑（iOS 适配版）
//

import Foundation
import AVFoundation
import os.log

#if !os(watchOS)

private let logger = Logger(subsystem: "app.hemory", category: "ADTS")

struct ADTSFrameHeaderiOS {
    let syncword: UInt16
    let id: UInt8
    let layer: UInt8
    let protectionAbsent: Bool
    let profile: UInt8
    let samplingFrequencyIndex: UInt8
    let channelConfiguration: UInt8
    let frameLength: Int
    
    var isValid: Bool {
        return syncword == 0xFFF && frameLength >= 7
    }
}

class ADTSVerificationServiceiOS {
    
    static func parseADTSHeader(from data: Data, at offset: Int) -> ADTSFrameHeaderiOS? {
        guard offset + 7 <= data.count else { return nil }
        
        let bytes = data.withUnsafeBytes { ptr -> [UInt8] in
            Array(ptr[offset..<(offset + 7)])
        }
        
        let syncword = (UInt16(bytes[0]) << 4) | (UInt16(bytes[1]) >> 4)
        guard syncword == 0xFFF else { return nil }
        
        let id = (bytes[1] >> 3) & 0x01
        let layer = (bytes[1] >> 1) & 0x03
        let protectionAbsent = (bytes[1] & 0x01) == 1
        let profile = (bytes[2] >> 6) & 0x03
        let samplingFrequencyIndex = (bytes[2] >> 2) & 0x0F
        let channelConfiguration = ((bytes[2] & 0x01) << 2) | ((bytes[3] >> 6) & 0x03)
        let frameLength = (Int(bytes[3] & 0x03) << 11) |
                         (Int(bytes[4]) << 3) |
                         (Int(bytes[5] & 0xE0) >> 5)
        
        return ADTSFrameHeaderiOS(
            syncword: syncword, id: id, layer: layer,
            protectionAbsent: protectionAbsent, profile: profile,
            samplingFrequencyIndex: samplingFrequencyIndex,
            channelConfiguration: channelConfiguration,
            frameLength: frameLength
        )
    }
    
    static func validateADTSData(_ data: Data) -> (lastGoodOffset: Int, frameCount: Int)? {
        var offset = 0
        var lastGoodOffset = 0
        var frameCount = 0
        
        while offset + 7 <= data.count {
            guard let header = parseADTSHeader(from: data, at: offset),
                  header.isValid else { break }
            guard offset + header.frameLength <= data.count else { break }
            offset += header.frameLength
            lastGoodOffset = offset
            frameCount += 1
        }
        
        return (lastGoodOffset: lastGoodOffset, frameCount: frameCount)
    }
    
    static func validateADTSFile(_ fileURL: URL) -> (lastGoodOffset: Int, frameCount: Int)? {
        guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else { return nil }
        return validateADTSData(data)
    }
    
    static func recoverADTSFile(_ fileURL: URL) -> URL? {
        guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else { return nil }
        
        guard let result = validateADTSData(data) else {
            logger.error("ADTS validation failed: \(fileURL.lastPathComponent)")
            return nil
        }
        
        if result.lastGoodOffset == data.count {
            logger.info("ADTS file is complete: \(result.frameCount) frames, \(data.count) bytes")
            return fileURL
        }
        
        if result.lastGoodOffset == 0 {
            logger.error("ADTS file has no valid frames: \(fileURL.lastPathComponent)")
            return nil
        }
        
        let truncatedData = data.prefix(result.lastGoodOffset)
        let lostBytes = data.count - result.lastGoodOffset
        logger.warning("ADTS file truncated: \(result.frameCount) frames kept, \(lostBytes) bytes lost")
        
        do {
            try truncatedData.write(to: fileURL, options: .atomic)
            return fileURL
        } catch {
            logger.error("Failed to write recovered ADTS file: \(error)")
            return nil
        }
    }
    
    static func isValidADTSFile(_ fileURL: URL) -> Bool {
        guard let result = validateADTSFile(fileURL) else { return false }
        return result.frameCount > 0
    }
}

#endif
