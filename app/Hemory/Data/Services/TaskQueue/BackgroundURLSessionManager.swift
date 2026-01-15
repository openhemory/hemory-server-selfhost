//
//  BackgroundURLSessionManager.swift
//  Hemory
//
//  后台网络会话管理器 - 系统托管上传/下载
//

import Foundation
import os.log

final class BackgroundURLSessionManager: NSObject, @unchecked Sendable {
    static let shared = BackgroundURLSessionManager()
    
    private let logger = Logger(subsystem: "app.hemory", category: "BackgroundURLSession")
    
    private var backgroundSession: URLSession!
    
    private let completionHandlers = CompletionHandlerStorage()
    private let uploadProgressHandlers = ProgressHandlerStorage()
    private let downloadCompletionHandlers = DownloadCompletionStorage()
    
    private override init() {
        super.init()
        let config = URLSessionConfiguration.background(
            withIdentifier: "com.hemory.backgroundTransfer"
        )
        config.isDiscretionary = true
        config.sessionSendsLaunchEvents = true
        config.allowsCellularAccess = false
        backgroundSession = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }
    
    // MARK: - 上传文件
    
    func uploadFile(
        fileURL: URL,
        to uploadURL: URL,
        taskId: String,
        contentType: String = "audio/wav",
        onProgress: @escaping @Sendable (Double) -> Void
    ) {
        var request = URLRequest(url: uploadURL)
        request.httpMethod = "PUT"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue("BlockBlob", forHTTPHeaderField: "x-ms-blob-type")
        
        let task = backgroundSession.uploadTask(with: request, fromFile: fileURL)
        task.taskDescription = taskId
        uploadProgressHandlers.set(handler: onProgress, for: taskId)
        task.resume()
        
        logger.info("Background upload started: \(taskId)")
    }
    
    // MARK: - 下载文件
    
    func downloadFile(
        from url: URL,
        taskId: String,
        completion: @escaping @Sendable (URL?, Error?) -> Void
    ) {
        let task = backgroundSession.downloadTask(with: url)
        task.taskDescription = taskId
        downloadCompletionHandlers.set(handler: completion, for: taskId)
        task.resume()
        
        logger.info("Background download started: \(taskId)")
    }
    
    // MARK: - App 被唤醒时调用
    
    func handleEventsForBackgroundURLSession(
        identifier: String,
        completionHandler: @escaping @Sendable () -> Void
    ) {
        completionHandlers.set(handler: completionHandler, for: identifier)
    }
}

// MARK: - URLSession Delegates

extension BackgroundURLSessionManager: URLSessionDelegate, URLSessionTaskDelegate, URLSessionDownloadDelegate {
    
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        guard let taskId = task.taskDescription else { return }
        let progress = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        uploadProgressHandlers.get(for: taskId)?(progress)
    }
    
    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let taskId = downloadTask.taskDescription else { return }
        downloadCompletionHandlers.get(for: taskId)?(location, nil)
        downloadCompletionHandlers.remove(for: taskId)
        logger.info("Background download completed: \(taskId)")
    }
    
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let taskId = task.taskDescription else { return }
        
        if let error = error {
            logger.error("Background task failed: \(taskId) - \(error.localizedDescription)")
            downloadCompletionHandlers.get(for: taskId)?(nil, error)
        }
        
        uploadProgressHandlers.remove(for: taskId)
        downloadCompletionHandlers.remove(for: taskId)
    }
    
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            self.completionHandlers.executeAll()
        }
    }
}

// MARK: - Thread-safe Storage

private final class CompletionHandlerStorage: @unchecked Sendable {
    private var handlers: [String: () -> Void] = [:]
    private let lock = NSLock()
    
    func set(handler: @escaping () -> Void, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        handlers[key] = handler
    }
    
    func executeAll() {
        lock.lock()
        let allHandlers = handlers
        handlers.removeAll()
        lock.unlock()
        allHandlers.values.forEach { $0() }
    }
}

private final class ProgressHandlerStorage: @unchecked Sendable {
    private var handlers: [String: (Double) -> Void] = [:]
    private let lock = NSLock()
    
    func set(handler: @escaping (Double) -> Void, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        handlers[key] = handler
    }
    
    func get(for key: String) -> ((Double) -> Void)? {
        lock.lock()
        defer { lock.unlock() }
        return handlers[key]
    }
    
    func remove(for key: String) {
        lock.lock()
        defer { lock.unlock() }
        handlers.removeValue(forKey: key)
    }
}

private final class DownloadCompletionStorage: @unchecked Sendable {
    private var handlers: [String: (URL?, Error?) -> Void] = [:]
    private let lock = NSLock()
    
    func set(handler: @escaping (URL?, Error?) -> Void, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        handlers[key] = handler
    }
    
    func get(for key: String) -> ((URL?, Error?) -> Void)? {
        lock.lock()
        defer { lock.unlock() }
        return handlers[key]
    }
    
    func remove(for key: String) {
        lock.lock()
        defer { lock.unlock() }
        handlers.removeValue(forKey: key)
    }
}
