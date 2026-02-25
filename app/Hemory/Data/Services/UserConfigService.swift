//
//  UserConfigService.swift
//  Hemory
//
//  用户配置同步服务 — 读写 vault 中的 config.json
//

import Foundation
import os.log

extension Notification.Name {
    static let defaultWakeHourChanged = Notification.Name("defaultWakeHourChanged")
}

actor UserConfigService {
    static let shared = UserConfigService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "UserConfig")
    
    private init() {}
    
    // MARK: - Keys
    
    static let defaultWakeHourKey = "timeline.defaultWakeHour"
    
    // MARK: - Recording Schedule
    
    var recordingSchedule: RecordingSchedule? {
        RecordingSchedule.load()
    }
    
    func saveSchedule(_ schedule: RecordingSchedule) {
        schedule.save()
        Task { @MainActor in
            WatchConnectivityService.shared.syncScheduleToWatch(schedule)
        }
        Task { await syncToVault() }
    }
    
    func loadSchedule() -> RecordingSchedule? {
        RecordingSchedule.load()
    }
    
    // MARK: - Local
    
    var defaultWakeHour: Int {
        if let stored = UserDefaults.standard.object(forKey: Self.defaultWakeHourKey) as? Int {
            return stored
        }
        return 7
    }
    
    func setDefaultWakeHour(_ hour: Int) {
        UserDefaults.standard.set(hour, forKey: Self.defaultWakeHourKey)
        NotificationCenter.default.post(name: .defaultWakeHourChanged, object: nil, userInfo: ["hour": hour])
        Task { await syncToVault() }
    }
    
    // MARK: - Vault Sync
    
    func syncFromVault() async {
        guard let baseURL = await AuthManager.shared.getVaultEndpoint(),
              let url = URL(string: "\(baseURL)/api/v1/user/config") else {
            logger.info("⚙️ [config] vault endpoint unavailable, skip sync")
            return
        }
        
        guard let token = try? await AuthManager.shared.ensureValidToken() else {
            logger.warning("⚙️ [config] no valid token, skip sync")
            return
        }
        
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
                logger.warning("⚙️ [config] GET failed: \((response as? HTTPURLResponse)?.statusCode ?? 0)")
                return
            }
            
            if let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let wakeHour = config["default_wake_hour"] as? Int, (0...23).contains(wakeHour) {
                    UserDefaults.standard.set(wakeHour, forKey: Self.defaultWakeHourKey)
                    logger.info("⚙️ [config] synced from vault: default_wake_hour=\(wakeHour)")
                }
                
                if let scheduleDict = config["recording_schedule"],
                   let scheduleData = try? JSONSerialization.data(withJSONObject: scheduleDict),
                   let schedule = try? JSONDecoder().decode(RecordingSchedule.self, from: scheduleData) {
                    schedule.save()
                    logger.info("⚙️ [config] synced recording_schedule from vault")
                    Task { @MainActor in
                        WatchConnectivityService.shared.syncScheduleToWatch(schedule)
                    }
                }
            }
        } catch {
            logger.warning("⚙️ [config] sync from vault failed: \(error.localizedDescription)")
        }
    }
    
    func syncToVault() async {
        guard let baseURL = await AuthManager.shared.getVaultEndpoint(),
              let url = URL(string: "\(baseURL)/api/v1/user/config") else {
            logger.info("⚙️ [config] vault endpoint unavailable, skip push")
            return
        }
        
        guard let token = try? await AuthManager.shared.ensureValidToken() else {
            logger.warning("⚙️ [config] no valid token, skip push")
            return
        }
        
        var body: [String: Any] = [
            "default_wake_hour": defaultWakeHour
        ]
        
        if let schedule = RecordingSchedule.load(),
           let scheduleData = try? JSONEncoder().encode(schedule),
           let scheduleDict = try? JSONSerialization.jsonObject(with: scheduleData) {
            body["recording_schedule"] = scheduleDict
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            logger.info("⚙️ [config] pushed to vault: status=\(status)")
        } catch {
            logger.warning("⚙️ [config] push to vault failed: \(error.localizedDescription)")
        }
    }
}
