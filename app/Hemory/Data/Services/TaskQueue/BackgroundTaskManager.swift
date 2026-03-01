//
//  BackgroundTaskManager.swift
//  Hemory
//
//  后台任务管理器 - 符合 Apple 审核要求
//

import BackgroundTasks
import UIKit
import os.log

final class BackgroundTaskManager: Sendable {
    static let shared = BackgroundTaskManager()
    
    static let speechRecognitionTaskId = "com.hemory.speechRecognition"
    static let dataSyncTaskId = "com.hemory.dataSync"
    static let audioUploadTaskId = "com.hemory.audioUpload"
    
    private let logger = Logger(subsystem: "app.hemory", category: "BackgroundTask")
    
    private init() {}
    
    // MARK: - 注册后台任务
    
    func registerBackgroundTasks() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.speechRecognitionTaskId,
            using: nil
        ) { task in
            self.handleSpeechRecognitionTask(task as! BGProcessingTask)
        }
        
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.dataSyncTaskId,
            using: nil
        ) { task in
            self.handleDataSyncTask(task as! BGAppRefreshTask)
        }
        
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.audioUploadTaskId,
            using: nil
        ) { task in
            self.handleAudioUploadTask(task as! BGProcessingTask)
        }
        
        logger.info("Background tasks registered")
    }
    
    // MARK: - 调度后台任务
    
    func scheduleSpeechRecognitionTask() {
        let request = BGProcessingTaskRequest(identifier: Self.speechRecognitionTaskId)
        request.requiresNetworkConnectivity = false
        request.requiresExternalPower = true
        
        do {
            try BGTaskScheduler.shared.submit(request)
            logger.info("Speech recognition task scheduled")
        } catch {
            logger.error("Failed to schedule speech recognition task: \(error.localizedDescription)")
        }
    }
    
    func scheduleDataSyncTask() {
        let request = BGAppRefreshTaskRequest(identifier: Self.dataSyncTaskId)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        
        do {
            try BGTaskScheduler.shared.submit(request)
            logger.info("Data sync task scheduled")
        } catch {
            logger.error("Failed to schedule data sync task: \(error.localizedDescription)")
        }
    }
    
    func scheduleAudioUploadTask() {
        let request = BGProcessingTaskRequest(identifier: Self.audioUploadTaskId)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        
        do {
            try BGTaskScheduler.shared.submit(request)
            logger.info("Audio upload task scheduled")
        } catch {
            logger.error("Failed to schedule audio upload task: \(error.localizedDescription)")
        }
    }
    
    // MARK: - 处理后台任务
    
    private func handleSpeechRecognitionTask(_ task: BGProcessingTask) {
        logger.info("Handling speech recognition background task")
        
        task.expirationHandler = {
            Task { await TaskQueueService.shared.pause() }
        }
        
        Task {
            let tasks = await TaskQueueService.shared.getAllTasks()
            let speechTasks = tasks.filter { $0.type == .speechRecognition && $0.status == .pending }
            
            if speechTasks.isEmpty {
                task.setTaskCompleted(success: true)
                return
            }
            
            await TaskQueueService.shared.resume()
            
            for await event in await TaskQueueService.shared.events {
                if case .queueEmpty = event {
                    task.setTaskCompleted(success: true)
                    return
                }
            }
        }
    }
    
    private func handleDataSyncTask(_ task: BGAppRefreshTask) {
        logger.info("Handling data sync background task")
        
        task.expirationHandler = {
            task.setTaskCompleted(success: false)
        }
        
        Task {
            let tasks = await TaskQueueService.shared.getAllTasks()
            let syncTasks = tasks.filter {
                ($0.type == .cloudUpload || $0.type == .cloudDownload) && $0.status == .pending
            }
            
            if syncTasks.isEmpty {
                task.setTaskCompleted(success: true)
                scheduleDataSyncTask()
                return
            }
            
            await TaskQueueService.shared.resume()
            task.setTaskCompleted(success: true)
            scheduleDataSyncTask()
        }
    }
    
    private func handleAudioUploadTask(_ task: BGProcessingTask) {
        logger.info("Handling audio upload background task")
        
        task.expirationHandler = {
            task.setTaskCompleted(success: false)
        }
        
        Task {
            let hasPending = await MainActor.run { iPhoneVaultUploader.shared.pendingCount > 0 }
            if hasPending {
                await MainActor.run { iPhoneVaultUploader.shared.forceRetryAll() }
                // Wait a bit for uploads to progress then complete
                try? await Task.sleep(nanoseconds: 25_000_000_000) // 25s
            }
            task.setTaskCompleted(success: true)
            scheduleAudioUploadTask()
        }
    }
    
    // MARK: - App 生命周期
    
    func handleAppDidEnterBackground() {
        // Schedule audio upload if pending
        if iPhoneVaultUploader.shared.pendingCount > 0 {
            scheduleAudioUploadTask()
        }
        
        Task {
            let tasks = await TaskQueueService.shared.getAllTasks()
            
            if tasks.contains(where: { $0.type == .speechRecognition && $0.status == .pending }) {
                scheduleSpeechRecognitionTask()
            }
            
            if tasks.contains(where: { ($0.type == .cloudUpload || $0.type == .cloudDownload) && $0.status == .pending }) {
                scheduleDataSyncTask()
            }
        }
    }
}

// MARK: - 前台任务延续

extension TaskQueueService {
    func beginBackgroundTask() -> UIBackgroundTaskIdentifier {
        return UIApplication.shared.beginBackgroundTask { [weak self] in
            Task { await self?.pause() }
        }
    }
    
    func endBackgroundTask(_ taskId: UIBackgroundTaskIdentifier) {
        UIApplication.shared.endBackgroundTask(taskId)
    }
}
