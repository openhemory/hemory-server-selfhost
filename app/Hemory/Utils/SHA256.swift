//
//  SHA256.swift
//  Hemory
//
//  SHA-256 计算工具 - 用于文件校验
//

import Foundation
import CryptoKit

struct SHA256Helper {
    
    /// 计算 Data 的 SHA-256
    static func hash(data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.compactMap { String(format: "%02x", $0) }.joined()
    }
    
    /// 计算文件的 SHA-256（流式读取，适合大文件）
    static func hash(at url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        
        var hasher = SHA256()
        let bufferSize = 64 * 1024 // 64KB buffer
        
        while autoreleasepool(invoking: {
            guard let chunk = try? handle.read(upToCount: bufferSize),
                  !chunk.isEmpty else {
                return false
            }
            hasher.update(data: chunk)
            return true
        }) {}
        
        let digest = hasher.finalize()
        return digest.compactMap { String(format: "%02x", $0) }.joined()
    }
    
    /// 计算文件的 SHA-256（简化版，适合小文件）
    static func hashSimple(at url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else {
            return nil
        }
        return hash(data: data)
    }
}
