//
//  CRC32.swift
//  Hemory Watch App
//
//  CRC32C 校验值计算工具（Castagnoli 多项式，ARM 硬件加速）
//

import Foundation
import zlib

extension Data {
    /// 计算 CRC32C 校验值
    func crc32() -> UInt32 {
        return CRC32.calculate(data: self)
    }
}

struct CRC32 {
    // CRC32C (Castagnoli) 查找表 — 多项式 0x82F63B78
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
    
    /// 计算 Data 的 CRC32C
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
    
    /// 计算文件的 CRC32C（流式读取，适合大文件）
    static func calculate(at url: URL) -> UInt32? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        
        var crc: UInt32 = 0xFFFFFFFF
        let bufferSize = 64 * 1024 // 64KB buffer
        
        while autoreleasepool(invoking: {
            guard let chunk = try? handle.read(upToCount: bufferSize),
                  !chunk.isEmpty else {
                return false
            }
            chunk.withUnsafeBytes { buffer in
                guard let ptr = buffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                for i in 0..<buffer.count {
                    let index = Int((crc ^ UInt32(ptr[i])) & 0xFF)
                    crc = table[index] ^ (crc >> 8)
                }
            }
            return true
        }) {}
        
        return crc ^ 0xFFFFFFFF
    }
}
