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
        
        task.expirationHandler = { [self] in
            logger.info("Audio upload background task expired")
            task.setTaskCompleted(success: false)
            // 还有待上传项时重新调度
            if iPhoneVaultUploader.shared.pendingCount > 0 {
                scheduleAudioUploadTask()
            }
        }
        
        Task {
            let hasPending = await MainActor.run { iPhoneVaultUploader.shared.pendingCount > 0 }
            guard hasPending else {
                task.setTaskCompleted(success: true)
                return
            }
            
            // 同步上传状态 + 触发队列
            await iPhoneVaultUploader.shared.syncUploadStatus()
            await MainActor.run { iPhoneVaultUploader.shared.resumePendingUploadsIfNeeded(trigger: "BGProcessingTask") }
            
            // 持续等待直到队列清空或 task 过期（expirationHandler 会触发）
            while await MainActor.run(body: { iPhoneVaultUploader.shared.pendingCount > 0 && iPhoneVaultUploader.shared.isQueueProcessing }) {
                try? await Task.sleep(nanoseconds: 5_000_000_000) // 每 5 秒检查一次
            }
            
            task.setTaskCompleted(success: true)
            // 还有待上传项时继续调度
            if iPhoneVaultUploader.shared.pendingCount > 0 {
                scheduleAudioUploadTask()
            }
        }
    }
    
    // MARK: - App 生命周期
    
    func handleAppDidEnterBackground() {
        // 立即触发上传队列（利用前台→后台过渡时间）
        if iPhoneVaultUploader.shared.pendingCount > 0 {
            // 申请 UIBackgroundTask 延长执行时间（约 30 秒）
            var bgTaskId: UIBackgroundTaskIdentifier = .invalid
            bgTaskId = UIApplication.shared.beginBackgroundTask {
                UIApplication.shared.endBackgroundTask(bgTaskId)
            }
            
            iPhoneVaultUploader.shared.resumePendingUploadsIfNeeded(trigger: "applicationDidEnterBackground")
            
            // 延迟结束 background task，让上传尽可能多跑一会
            DispatchQueue.main.asyncAfter(deadline: .now() + 25) {
                UIApplication.shared.endBackgroundTask(bgTaskId)
            }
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
