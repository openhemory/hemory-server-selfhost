//
//  RecordingCardSettingsViewModel.swift
//  Hemory
//
//  录音卡设置视图模型
//

import Foundation
import Combine
import CoreBluetooth

@MainActor
class RecordingCardSettingsViewModel: ObservableObject {
    @Published var discoveredDevices: [BluetoothDevice] = []
    @Published var connectedDevice: BluetoothDevice?
    @Published var isScanning = false
    @Published var isConnecting = false
    @Published var errorMessage: String?
    @Published var bluetoothState: CBManagerState = .unknown
    
    private var cancellables = Set<AnyCancellable>()
    
    init() {
        setupBindings()
    }
    
    private func setupBindings() {
        BluetoothManager.shared.$discoveredDevices
            .receive(on: DispatchQueue.main)
            .assign(to: &$discoveredDevices)
        
        BluetoothManager.shared.$connectedDevice
            .receive(on: DispatchQueue.main)
            .assign(to: &$connectedDevice)
        
        BluetoothManager.shared.$isScanning
            .receive(on: DispatchQueue.main)
            .assign(to: &$isScanning)
        
        BluetoothManager.shared.$currentError
            .receive(on: DispatchQueue.main)
            .map { $0?.localizedDescription }
            .assign(to: &$errorMessage)
    }
    
    var isBluetoothReady: Bool {
        BluetoothManager.shared.isBluetoothEnabled
    }
    
    var bluetoothStatusMessage: String? {
        if !BluetoothManager.shared.isBluetoothEnabled {
            return "Please enable Bluetooth in Settings to connect your recording device"
        }
        return nil
    }
    
    func checkBluetoothStatus() {
        // 蓝牙状态会在 BluetoothManager 初始化时自动检查
        // centralManager 创建后会触发 centralManagerDidUpdateState
    }
    
    func startScanning() {
        guard BluetoothManager.shared.isBluetoothEnabled else {
            errorMessage = "Bluetooth is not available. Please enable it in Settings."
            return
        }
        BluetoothManager.shared.startScanning()
    }
    
    func stopScanning() {
        BluetoothManager.shared.stopScanning()
    }
    
    func connect(to device: BluetoothDevice) {
        isConnecting = true
        
        // 使用任务队列连接设备，优先级为 normal (1)
        let task = RecordingCardConnectTask(
            deviceId: device.id.uuidString,
            deviceName: device.name,
            priority: .normal
        )
        
        Task {
            await TaskQueueService.shared.enqueue(task)
            // 等待连接完成
            try? await Task.sleep(for: .seconds(5))
            isConnecting = false
        }
    }
    
    func disconnect() {
        BluetoothManager.shared.disconnect()
    }
}
