//
//  CRC32.swift
//  Hemory Watch App
//
//  CRC32 校验值计算工具
//

import Foundation

extension Data {
    /// 计算 CRC32 校验值
    func crc32() -> UInt32 {
        return CRC32.calculate(data: self)
    }
}

struct CRC32 {
    private static let table: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                if c & 1 == 1 {
                    c = 0xEDB88320 ^ (c >> 1)
                } else {
                    c = c >> 1
                }
            }
            return c
        }
    }()
    
    /// 计算 Data 的 CRC32
    static func calculate(data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            let index = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = table[index] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }
    
    /// 计算文件的 CRC32（流式读取，适合大文件）
    static func calculate(at url: URL) -> UInt32? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        
        var crc: UInt32 = 0xFFFFFFFF
        let bufferSize = 64 * 1024 // 64KB buffer
        
        while true {
            autoreleasepool {
                guard let chunk = try? handle.read(upToCount: bufferSize),
                      !chunk.isEmpty else {
                    return
                }
                for byte in chunk {
                    let index = Int((crc ^ UInt32(byte)) & 0xFF)
                    crc = table[index] ^ (crc >> 8)
                }
            }
            
            // Check if we've reached end of file
            if let currentOffset = try? handle.offset(),
               let fileSize = try? handle.seekToEnd(),
               currentOffset >= fileSize {
                break
            }
            try? handle.seek(toOffset: (try? handle.offset()) ?? 0)
        }
        
        return crc ^ 0xFFFFFFFF
    }
    
    /// 计算文件的 CRC32（简化版，适合小文件）
    static func calculateSimple(at url: URL) -> UInt32? {
        guard let data = try? Data(contentsOf: url) else {
            return nil
        }
        return calculate(data: data)
    }
}
