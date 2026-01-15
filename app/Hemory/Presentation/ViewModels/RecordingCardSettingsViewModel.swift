//
//  RecordingCardSettingsViewModel.swift
//  Hemory
//
//  录音卡设置视图模型
//

import Foundation
import Combine

@MainActor
class RecordingCardSettingsViewModel: ObservableObject {
    @Published var discoveredDevices: [BluetoothDevice] = []
    @Published var connectedDevice: BluetoothDevice?
    @Published var isScanning = false
    @Published var isConnecting = false
    @Published var errorMessage: String?
    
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
    
    func checkBluetoothStatus() {
        if !BluetoothManager.shared.isBluetoothEnabled {
            errorMessage = "请在设置中开启蓝牙"
        }
    }
    
    func startScanning() {
        BluetoothManager.shared.startScanning()
    }
    
    func stopScanning() {
        BluetoothManager.shared.stopScanning()
    }
    
    func connect(to device: BluetoothDevice) {
        isConnecting = true
        
        Task {
            do {
                try await BluetoothManager.shared.connect(to: device)
                // 获取设备状态
                _ = try await BluetoothManager.shared.getDeviceStatus()
            } catch {
                errorMessage = error.localizedDescription
            }
            isConnecting = false
        }
    }
    
    func disconnect() {
        BluetoothManager.shared.disconnect()
    }
}
