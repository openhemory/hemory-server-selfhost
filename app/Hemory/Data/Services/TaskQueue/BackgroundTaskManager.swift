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
    static let watchFileSyncTaskId = "com.hemory.watchFileSync"
    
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
            forTaskWithIdentifier: Self.watchFileSyncTaskId,
            using: nil
        ) { task in
            self.handleWatchFileSyncTask(task as! BGProcessingTask)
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
    
    func scheduleWatchFileSyncTask() {
        let request = BGProcessingTaskRequest(identifier: Self.watchFileSyncTaskId)
        request.requiresNetworkConnectivity = false
        request.requiresExternalPower = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60)
        
        do {
            try BGTaskScheduler.shared.submit(request)
            logger.info("Watch file sync task scheduled")
        } catch {
            logger.error("Failed to schedule watch file sync task: \(error.localizedDescription)")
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
    
    private func handleWatchFileSyncTask(_ task: BGProcessingTask) {
        logger.info("Handling watch file sync background task")
        
        task.expirationHandler = {
            Task { await TaskQueueService.shared.pause() }
            task.setTaskCompleted(success: false)
        }
        
        Task {
            let tasks = await TaskQueueService.shared.getAllTasks()
            let watchSyncTasks = tasks.filter { $0.type == .watchFileSync && $0.status == .pending }
            
            if watchSyncTasks.isEmpty {
                task.setTaskCompleted(success: true)
                return
            }
            
            logger.info("Found \(watchSyncTasks.count) pending watch sync tasks")
            
            await TaskQueueService.shared.resume()
            
            // Wait for tasks to complete or timeout
            var completedCount = 0
            let totalCount = watchSyncTasks.count
            
            for await event in await TaskQueueService.shared.events {
                switch event {
                case .taskCompleted(let taskId):
                    if watchSyncTasks.contains(where: { $0.id == taskId }) {
                        completedCount += 1
                        if completedCount >= totalCount {
                            task.setTaskCompleted(success: true)
                            return
                        }
                    }
                case .taskFailed(let taskId, _):
                    if watchSyncTasks.contains(where: { $0.id == taskId }) {
                        completedCount += 1
                        if completedCount >= totalCount {
                            task.setTaskCompleted(success: true)
                            scheduleWatchFileSyncTask()
                            return
                        }
                    }
                case .queueEmpty:
                    task.setTaskCompleted(success: true)
                    return
                default:
                    break
                }
            }
        }
    }
    
    // MARK: - App 生命周期
    
    func handleAppDidEnterBackground() {
        Task {
            let tasks = await TaskQueueService.shared.getAllTasks()
            
            if tasks.contains(where: { $0.type == .speechRecognition && $0.status == .pending }) {
                scheduleSpeechRecognitionTask()
            }
            
            if tasks.contains(where: { ($0.type == .cloudUpload || $0.type == .cloudDownload) && $0.status == .pending }) {
                scheduleDataSyncTask()
            }
            
            if tasks.contains(where: { $0.type == .watchFileSync && $0.status == .pending }) {
                scheduleWatchFileSyncTask()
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
