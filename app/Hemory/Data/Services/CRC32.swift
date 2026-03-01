//
//  CRC32.swift
//  Hemory
//
//  CRC32C 校验值计算工具（与 Watch App 一致）
//

import Foundation

struct CRC32 {
    private static let table: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                if c & 1 == 1 {
                    c = 0x82F63B78 ^ (c >> 1)
                } else {
                    c = c >> 1
                }
            }
            return c
        }
    }()
    
    static func calculate(data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        data.withUnsafeBytes { buffer in
            guard let ptr = buffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            for i in 0..<buffer.count {
                let index = Int((crc ^ UInt32(ptr[i])) & 0xFF)
                crc = table[index] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFFFFFF
    }
    
    static func calculate(at url: URL) throws -> UInt32 {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        
        var crc: UInt32 = 0xFFFFFFFF
        let bufferSize = 64 * 1024
        
        while true {
            let chunk = try handle.read(upToCount: bufferSize)
            guard let chunk, !chunk.isEmpty else { break }
            chunk.withUnsafeBytes { buffer in
                guard let ptr = buffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                for i in 0..<buffer.count {
                    let index = Int((crc ^ UInt32(ptr[i])) & 0xFF)
                    crc = table[index] ^ (crc >> 8)
                }
            }
        }
        
        return crc ^ 0xFFFFFFFF
    }
}
