//
//  RecordingCardSettingsView.swift
//  Hemory
//
//  录音卡设置视图 - 管理蓝牙录音设备
//

import SwiftUI

struct RecordingCardSettingsView: View {
    @Binding var isPresented: Bool
    @StateObject private var viewModel = RecordingCardSettingsViewModel()
    var safeAreaTop: CGFloat = 0
    
    var body: some View {
        ZStack {
            // 背景
            Color.black.ignoresSafeArea()
            
            // 背景装饰
            Circle()
                .fill(Color.blue.opacity(0.12))
                .frame(width: 200, height: 200)
                .blur(radius: 80)
                .offset(x: 50, y: -50)
            
            Circle()
                .fill(Color.purple.opacity(0.08))
                .frame(width: 250, height: 250)
                .blur(radius: 100)
                .offset(x: 200, y: 50)
            
            VStack(spacing: 0) {
                headerView
                
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 20) {
                        // 蓝牙未启用提示
                        if let message = viewModel.bluetoothStatusMessage {
                            bluetoothDisabledView(message: message)
                        } else if let device = viewModel.connectedDevice {
                            connectedDeviceCard(device)
                            actionButtons
                        } else if viewModel.isScanning {
                            scanningView
                        } else if !viewModel.discoveredDevices.isEmpty {
                            discoveredDevicesSection
                        } else {
                            emptyStateView
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 100)
                }
            }
            
            // 连接中遮罩
            if viewModel.isConnecting {
                connectingOverlay
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(edges: .bottom)
        .alert("错误", isPresented: .constant(viewModel.errorMessage != nil)) {
            Button("确定") { viewModel.errorMessage = nil }
        } message: {
            if let error = viewModel.errorMessage {
                Text(error)
            }
        }
        .onAppear {
            viewModel.checkBluetoothStatus()
        }
    }
    
    // MARK: - Header
    private var headerView: some View {
        ZStack {
            // 标题居中
            Text("Connected Device")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.gray)
            
            HStack {
                // 返回按钮
                Button { isPresented = false } label: {
                    Circle()
                        .fill(Color.white.opacity(0.05))
                        .overlay(
                            Circle().stroke(Color.white.opacity(0.1), lineWidth: 1)
                        )
                        .frame(width: 48, height: 48)
                        .overlay(
                            Image(systemName: "chevron.left")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundColor(.gray)
                        )
                }
                
                Spacer()
                
                // 占位
                Color.clear.frame(width: 48, height: 48)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, safeAreaTop + 16)
        .padding(.bottom, 16)
    }
    
    // MARK: - Connected Device Card
    private func connectedDeviceCard(_ device: BluetoothDevice) -> some View {
        VStack(spacing: 0) {
            // 设备名称和连接状态
            HStack {
                Text(device.name)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.white)
                
                Spacer()
                
                HStack(spacing: 8) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 10, height: 10)
                    Text("Connected")
                        .font(.system(size: 14))
                        .foregroundColor(.green)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 16)
            
            // 分隔线
            Rectangle()
                .fill(Color.gray.opacity(0.2))
                .frame(height: 1)
                .padding(.horizontal, 16)
            
            // Device Status Section
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader(icon: "info.circle", title: "DEVICE STATUS")
                
                if let battery = device.batteryLevel {
                    statusRow(icon: "battery.100", title: "Battery", value: "\(battery)%")
                }
                
                if let used = device.storageUsed, let total = device.storageTotal {
                    statusRow(icon: "internaldrive", title: "Storage", value: formatStorage(used: used, total: total))
                }
            }
            .padding(16)
            
            // 分隔线
            Rectangle()
                .fill(Color.gray.opacity(0.2))
                .frame(height: 1)
                .padding(.horizontal, 16)
            
            // Product Info Section
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader(icon: nil, title: "PRODUCT INFO")
                
                statusRow(icon: "info.circle", title: "Model", value: "AI Note")
                statusRow(icon: "number", title: "Device ID", value: String(device.id.uuidString.prefix(8)) + "...")
            }
            .padding(16)
            
            // 分隔线
            Rectangle()
                .fill(Color.gray.opacity(0.2))
                .frame(height: 1)
                .padding(.horizontal, 16)
            
            // Version Info Section
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader(icon: nil, title: "VERSION INFO")
                
                if let firmware = device.firmwareVersion {
                    statusRow(icon: "info.circle", title: "Firmware", value: firmware)
                } else {
                    statusRow(icon: "info.circle", title: "Firmware", value: "Unknown")
                }
            }
            .padding(16)
            
            // 分隔线
            Rectangle()
                .fill(Color.gray.opacity(0.2))
                .frame(height: 1)
                .padding(.horizontal, 16)
            
            // Time Sync Section
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader(icon: nil, title: "TIME SYNC")
                statusRow(icon: "clock", title: "Status", value: "Not Synced")
            }
            .padding(16)
            
            // 分隔线
            Rectangle()
                .fill(Color.gray.opacity(0.2))
                .frame(height: 1)
                .padding(.horizontal, 16)
            
            // WiFi Status Section
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader(icon: nil, title: "WIFI STATUS")
                statusRow(icon: "wifi.slash", title: "WiFi Mode", value: "Disabled")
            }
            .padding(16)
        }
        .background(
            LinearGradient(
                colors: [Color(white: 0.1), Color(white: 0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24)
                .stroke(Color.white.opacity(0.1), lineWidth: 1)
        )
        .cornerRadius(24)
    }
    
    private func sectionHeader(icon: String?, title: String) -> some View {
        HStack(spacing: 8) {
            if let icon = icon {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundColor(.gray)
            }
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.gray)
                .tracking(1)
        }
    }
    
    private func statusRow(icon: String, title: String, value: String) -> some View {
        HStack {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundColor(Color.gray.opacity(0.8))
                Text(title)
                    .font(.system(size: 14))
                    .foregroundColor(Color.gray.opacity(0.8))
            }
            Spacer()
            Text(value)
                .font(.system(size: 14))
                .foregroundColor(.white.opacity(0.9))
        }
    }
    
    // MARK: - Bluetooth Disabled View
    private func bluetoothDisabledView(message: String) -> some View {
        VStack(spacing: 24) {
            Image(systemName: "bluetooth.slash")
                .font(.system(size: 60))
                .foregroundColor(.orange.opacity(0.7))
            
            VStack(spacing: 8) {
                Text("Bluetooth Required")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white)
                
                Text(message)
                    .font(.system(size: 14))
                    .foregroundColor(.gray)
                    .multilineTextAlignment(.center)
            }
            
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "gear")
                        .font(.system(size: 14, weight: .medium))
                    Text("Open Settings")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 32)
                .padding(.vertical, 14)
                .background(Color.orange)
                .cornerRadius(25)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 80)
    }
    
    // MARK: - Action Buttons
    private var actionButtons: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                // Refresh Button
                Button {
                    Task {
                        _ = try? await BluetoothManager.shared.getDeviceStatus()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .medium))
                        Text("Refresh")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .foregroundColor(.white.opacity(0.9))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color(white: 0.15))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(Color.gray.opacity(0.3), lineWidth: 1)
                    )
                    .cornerRadius(16)
                }
                
                // Search New Button
                Button {
                    viewModel.startScanning()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14, weight: .medium))
                        Text("Search New")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.blue.opacity(0.3))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(Color.blue.opacity(0.5), lineWidth: 1)
                    )
                    .cornerRadius(16)
                }
            }
            
            // Disconnect Button
            Button {
                viewModel.disconnect()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "xmark.circle")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Disconnect Device")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(Color.red.opacity(0.9))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.red.opacity(0.15))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color.red.opacity(0.4), lineWidth: 1)
                )
                .cornerRadius(16)
            }
        }
    }
    
    // MARK: - Scanning View
    private var scanningView: some View {
        VStack(spacing: 24) {
            ProgressView()
                .scaleEffect(1.5)
                .tint(.blue)
            
            Text("Scanning for devices...")
                .font(.system(size: 16))
                .foregroundColor(.gray)
            
            Button {
                viewModel.stopScanning()
            } label: {
                Text("Cancel")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.white.opacity(0.7))
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                    .background(Color(white: 0.15))
                    .cornerRadius(12)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }
    
    // MARK: - Empty State
    private var emptyStateView: some View {
        VStack(spacing: 24) {
            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                .font(.system(size: 60))
                .foregroundColor(.gray.opacity(0.5))
            
            VStack(spacing: 8) {
                Text("No Device Connected")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white)
                
                Text("Make sure your recording device is turned on and nearby")
                    .font(.system(size: 14))
                    .foregroundColor(.gray)
                    .multilineTextAlignment(.center)
            }
            
            Button {
                viewModel.startScanning()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .medium))
                    Text("Start Scanning")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 32)
                .padding(.vertical, 14)
                .background(
                    LinearGradient(
                        colors: [.blue, .purple],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .cornerRadius(25)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 80)
    }
    
    // MARK: - Discovered Devices Section
    private var discoveredDevicesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("DISCOVERED DEVICES")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.gray)
                .tracking(1)
                .padding(.horizontal, 4)
            
            VStack(spacing: 0) {
                ForEach(Array(viewModel.discoveredDevices.enumerated()), id: \.element.id) { index, device in
                    if viewModel.connectedDevice?.id != device.id {
                        Button {
                            viewModel.connect(to: device)
                        } label: {
                            deviceRow(device)
                        }
                        
                        if index < viewModel.discoveredDevices.count - 1 {
                            Rectangle()
                                .fill(Color.gray.opacity(0.2))
                                .frame(height: 1)
                                .padding(.horizontal, 16)
                        }
                    }
                }
            }
            .background(Color(white: 0.1))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
            )
            .cornerRadius(16)
        }
    }
    
    private func deviceRow(_ device: BluetoothDevice) -> some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color.blue.opacity(0.2))
                .frame(width: 40, height: 40)
                .overlay(
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 16))
                        .foregroundColor(.blue)
                )
            
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.white)
                
                Text("Signal: \(device.rssi) dBm")
                    .font(.system(size: 12))
                    .foregroundColor(.gray)
            }
            
            Spacer()
            
            Image(systemName: "chevron.right")
                .font(.system(size: 14))
                .foregroundColor(.gray.opacity(0.5))
        }
        .padding(16)
        .contentShape(Rectangle())
    }
    
    // MARK: - Connecting Overlay
    private var connectingOverlay: some View {
        ZStack {
            Color.black.opacity(0.7).ignoresSafeArea()
            
            VStack(spacing: 20) {
                ProgressView()
                    .scaleEffect(1.5)
                    .tint(.blue)
                
                Text("Connecting...")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white)
            }
            .padding(40)
            .background(Color(white: 0.12))
            .overlay(
                RoundedRectangle(cornerRadius: 20)
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
            )
            .cornerRadius(20)
        }
    }
    
    // MARK: - Helpers
    private func formatStorage(used: Int, total: Int) -> String {
        let usedKB = Double(used) / 1024.0
        let totalMB = Double(total) / 1024.0 / 1024.0
        return String(format: "%.0f KB / %.0f MB", usedKB, totalMB)
    }
}

#Preview {
    RecordingCardSettingsView(isPresented: .constant(true))
}
