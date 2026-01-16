//
//  DevicePriorityService.swift
//  Hemory
//
//  管理录音设备优先级排序
//

import Foundation
import SwiftUI

// MARK: - Device Item Model
struct DeviceItem: Identifiable, Equatable, Transferable {
    let id: String
    let name: String
    let icon: String
    
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .text)
    }
}

extension DeviceItem: Codable {}

class DevicePriorityService: ObservableObject {
    static let shared = DevicePriorityService()
    
    private let userDefaultsKey = "devicePriorityOrder"
    
    // 默认设备列表
    private let defaultDevices: [DeviceItem] = [
        DeviceItem(id: "card", name: "录音卡", icon: "mic.fill"),
        DeviceItem(id: "phone", name: "手机", icon: "iphone"),
        DeviceItem(id: "watch", name: "手表", icon: "applewatch")
    ]
    
    @Published var devices: [DeviceItem] = []
    @Published var draggedDevice: DeviceItem?
    
    private init() {
        loadDeviceOrder()
    }
    
    // 加载设备排序
    func loadDeviceOrder() {
        if let savedOrder = UserDefaults.standard.array(forKey: userDefaultsKey) as? [String] {
            // 按保存的顺序排列设备
            var orderedDevices: [DeviceItem] = []
            for id in savedOrder {
                if let device = defaultDevices.first(where: { $0.id == id }) {
                    orderedDevices.append(device)
                }
            }
            // 添加任何新设备（不在保存列表中的）
            for device in defaultDevices {
                if !orderedDevices.contains(where: { $0.id == device.id }) {
                    orderedDevices.append(device)
                }
            }
            devices = orderedDevices
        } else {
            devices = defaultDevices
        }
    }
    
    // 保存设备排序
    func saveDeviceOrder() {
        let order = devices.map { $0.id }
        UserDefaults.standard.set(order, forKey: userDefaultsKey)
    }
    
    // 移动设备
    func moveDevices(from source: IndexSet, to destination: Int) {
        devices.move(fromOffsets: source, toOffset: destination)
        saveDeviceOrder()
    }
    
    // 处理拖放
    func handleDrop(droppedDevice: DeviceItem, targetDevice: DeviceItem) {
        guard let fromIndex = devices.firstIndex(where: { $0.id == droppedDevice.id }),
              let toIndex = devices.firstIndex(where: { $0.id == targetDevice.id }),
              fromIndex != toIndex else {
            return
        }
        
        withAnimation(.easeInOut(duration: 0.3)) {
            devices.remove(at: fromIndex)
            devices.insert(droppedDevice, at: toIndex)
        }
        saveDeviceOrder()
        draggedDevice = nil
    }
}
