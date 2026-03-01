//
//  NetworkUploadService.swift
//  Hemory
//
//  网络上传服务 - 文件上传
//

import Foundation
import os.log

actor NetworkUploadService {
    static let shared = NetworkUploadService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "NetworkUpload")
    
    private init() {}
    
    // MARK: - Upload
    
    func uploadFile(localURL: URL, uploadURL: String, contentType: String = "audio/m4a", 
                    progressHandler: ((Double) -> Void)? = nil) async throws {
        logger.info("Uploading file: \(localURL.lastPathComponent)")
        
        guard let url = URL(string: uploadURL) else {
            throw UploadError.invalidURL
        }
        
        let fileData = try Data(contentsOf: localURL)
        let fileSize = fileData.count
        
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue("BlockBlob", forHTTPHeaderField: "x-ms-blob-type")
        request.setValue("\(fileSize)", forHTTPHeaderField: "Content-Length")
        
        // 使用 URLSession 上传
        let (_, response) = try await URLSession.shared.upload(for: request, from: fileData)
        
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw UploadError.uploadFailed
        }
        
        logger.info("Upload completed: \(fileSize) bytes")
    }
    
    func uploadWithProgress(localURL: URL, uploadURL: String, contentType: String = "audio/m4a") -> AsyncThrowingStream<Double, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    guard let url = URL(string: uploadURL) else {
                        continuation.finish(throwing: UploadError.invalidURL)
                        return
                    }
                    
                    let fileData = try Data(contentsOf: localURL)
                    _ = fileData.count  // File size used for progress tracking
                    
                    var request = URLRequest(url: url)
                    request.httpMethod = "PUT"
                    request.setValue(contentType, forHTTPHeaderField: "Content-Type")
                    request.setValue("BlockBlob", forHTTPHeaderField: "x-ms-blob-type")
                    
                    let delegate = UploadProgressDelegate { progress in
                        continuation.yield(progress)
                    }
                    
                    let session = URLSession(configuration: NetworkLogInterceptor.configuration(), delegate: delegate, delegateQueue: nil)
                    let (_, response) = try await session.upload(for: request, from: fileData)
                    
                    guard let httpResponse = response as? HTTPURLResponse,
                          (200...299).contains(httpResponse.statusCode) else {
                        continuation.finish(throwing: UploadError.uploadFailed)
                        return
                    }
                    
                    continuation.yield(1.0)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }
    
    // MARK: - Download
    
    func downloadFile(downloadURL: String, localURL: URL) async throws {
        logger.info("Downloading to: \(localURL.lastPathComponent)")
        
        guard let url = URL(string: downloadURL) else {
            throw UploadError.invalidURL
        }
        
        let (data, response) = try await URLSession.shared.data(from: url)
        
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw UploadError.downloadFailed
        }
        
        try data.write(to: localURL)
        logger.info("Download completed: \(data.count) bytes")
    }
}

// MARK: - Progress Delegate

class UploadProgressDelegate: NSObject, URLSessionTaskDelegate {
    private let progressHandler: (Double) -> Void
    
    init(progressHandler: @escaping (Double) -> Void) {
        self.progressHandler = progressHandler
    }
    
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, 
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        let progress = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        progressHandler(progress)
    }
}

enum UploadError: Error {
    case invalidURL
    case uploadFailed
    case downloadFailed
}
