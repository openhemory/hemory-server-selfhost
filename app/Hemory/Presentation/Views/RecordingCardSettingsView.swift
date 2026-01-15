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
            Color.hemoryBackground.ignoresSafeArea()
            
            VStack(spacing: 0) {
                headerView
                
                ScrollView(showsIndicators: false) {
                    VStack(spacing: HemorySpacing.lg) {
                        // 已连接设备
                        if let device = viewModel.connectedDevice {
                            connectedDeviceSection(device)
                        }
                        
                        // 扫描设备
                        scanSection
                        
                        // 发现的设备列表
                        if !viewModel.discoveredDevices.isEmpty {
                            discoveredDevicesSection
                        }
                    }
                    .padding(.horizontal, HemorySpacing.md)
                    .padding(.bottom, HemorySpacing.xxl)
                }
            }
            
            // 连接中遮罩
            if viewModel.isConnecting {
                connectingOverlay
            }
        }
        .transition(.move(edge: .trailing))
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
        HStack {
            Button { isPresented = false } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
            }
            Spacer()
            Text("蓝牙录音卡")
                .font(HemoryFont.headline(18))
                .foregroundColor(.white)
            Spacer()
            
            // 扫描按钮
            Button {
                if viewModel.isScanning {
                    viewModel.stopScanning()
                } else {
                    viewModel.startScanning()
                }
            } label: {
                Image(systemName: viewModel.isScanning ? "stop.circle" : "arrow.clockwise")
                    .font(.system(size: 18))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
            }
            .disabled(viewModel.isConnecting)
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.top, safeAreaTop + HemorySpacing.md)
        .padding(.bottom, HemorySpacing.md)
    }
    
    // MARK: - Connected Device Section
    private func connectedDeviceSection(_ device: BluetoothDevice) -> some View {
        VStack(alignment: .leading, spacing: HemorySpacing.sm) {
            Text("已连接设备")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray500)
                .padding(.horizontal, 4)
            
            CardView(padding: 0) {
                VStack(spacing: 0) {
                    // 设备信息
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(Color.hemoryGreen.opacity(0.2))
                                .frame(width: 48, height: 48)
                            Image(systemName: "antenna.radiowaves.left.and.right")
                                .font(.system(size: 20))
                                .foregroundColor(.hemoryGreen)
                        }
                        
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(device.name)
                                    .font(HemoryFont.headline(16))
                                    .foregroundColor(.white)
                                
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.hemoryGreen)
                                    .font(.system(size: 14))
                            }
                            
                            Text("ID: \(device.id.uuidString.prefix(8))...")
                                .font(HemoryFont.small())
                                .foregroundColor(.hemoryGray500)
                        }
                        
                        Spacer()
                    }
                    .padding(HemorySpacing.md)
                    
                    Divider().background(Color.hemoryGray800).padding(.horizontal, HemorySpacing.md)
                    
                    // 电量
                    if let battery = device.batteryLevel {
                        deviceInfoRow(
                            icon: "battery.100",
                            iconColor: batteryColor(battery),
                            title: "电量",
                            value: "\(battery)%"
                        )
                        Divider().background(Color.hemoryGray800).padding(.horizontal, HemorySpacing.md)
                    }
                    
                    // 存储空间
                    if let used = device.storageUsed, let total = device.storageTotal {
                        deviceInfoRow(
                            icon: "internaldrive",
                            iconColor: .hemoryBlue,
                            title: "存储空间",
                            value: formatStorage(used: used, total: total)
                        )
                        Divider().background(Color.hemoryGray800).padding(.horizontal, HemorySpacing.md)
                    }
                    
                    // 固件版本
                    if let firmware = device.firmwareVersion {
                        deviceInfoRow(
                            icon: "cpu",
                            iconColor: .hemoryPurple,
                            title: "固件版本",
                            value: firmware
                        )
                        Divider().background(Color.hemoryGray800).padding(.horizontal, HemorySpacing.md)
                    }
                    
                    // 断开连接按钮
                    Button {
                        viewModel.disconnect()
                    } label: {
                        HStack {
                            Image(systemName: "xmark.circle")
                                .foregroundColor(.hemoryRed)
                            Text("断开连接")
                                .font(HemoryFont.body())
                                .foregroundColor(.hemoryRed)
                            Spacer()
                        }
                        .padding(HemorySpacing.md)
                    }
                }
            }
        }
    }
    
    private func deviceInfoRow(icon: String, iconColor: Color, title: String, value: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundColor(iconColor)
                .frame(width: 24)
            
            Text(title)
                .font(HemoryFont.body())
                .foregroundColor(.hemoryGray400)
            
            Spacer()
            
            Text(value)
                .font(HemoryFont.body())
                .foregroundColor(.white)
        }
        .padding(HemorySpacing.md)
    }
    
    // MARK: - Scan Section
    private var scanSection: some View {
        VStack(alignment: .leading, spacing: HemorySpacing.sm) {
            Text("扫描设备")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray500)
                .padding(.horizontal, 4)
            
            CardView {
                VStack(spacing: HemorySpacing.md) {
                    if viewModel.isScanning {
                        HStack(spacing: 12) {
                            ProgressView()
                                .progressViewStyle(CircularProgressViewStyle(tint: .hemoryBlue))
                            Text("正在扫描附近的录音卡...")
                                .font(HemoryFont.body())
                                .foregroundColor(.hemoryGray400)
                            Spacer()
                        }
                    } else if viewModel.discoveredDevices.isEmpty && viewModel.connectedDevice == nil {
                        emptyStateView
                    } else if viewModel.connectedDevice == nil {
                        Button {
                            viewModel.startScanning()
                        } label: {
                            HStack {
                                Image(systemName: "magnifyingglass")
                                Text("重新扫描")
                            }
                            .font(HemoryFont.body())
                            .foregroundColor(.hemoryBlue)
                        }
                    }
                }
            }
        }
    }
    
    private var emptyStateView: some View {
        VStack(spacing: HemorySpacing.md) {
            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                .font(.system(size: 40))
                .foregroundColor(.hemoryGray600)
            
            Text("未发现设备")
                .font(HemoryFont.headline(16))
                .foregroundColor(.white)
            
            Text("请确保录音卡已开机并在附近")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray500)
                .multilineTextAlignment(.center)
            
            Button {
                viewModel.startScanning()
            } label: {
                HStack {
                    Image(systemName: "magnifyingglass")
                    Text("开始扫描")
                }
                .font(HemoryFont.body())
                .foregroundColor(.white)
                .padding(.horizontal, 24)
                .padding(.vertical, 10)
                .background(LinearGradient.hemoryPrimaryGradient)
                .cornerRadius(HemoryRadius.md)
            }
        }
        .padding(.vertical, HemorySpacing.md)
    }
    
    // MARK: - Discovered Devices Section
    private var discoveredDevicesSection: some View {
        VStack(alignment: .leading, spacing: HemorySpacing.sm) {
            Text("发现的设备")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray500)
                .padding(.horizontal, 4)
            
            CardView(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(viewModel.discoveredDevices.enumerated()), id: \.element.id) { index, device in
                        if viewModel.connectedDevice?.id != device.id {
                            Button {
                                viewModel.connect(to: device)
                            } label: {
                                deviceRow(device)
                            }
                            
                            if index < viewModel.discoveredDevices.count - 1 {
                                Divider().background(Color.hemoryGray800).padding(.horizontal, HemorySpacing.md)
                            }
                        }
                    }
                }
            }
        }
    }
    
    private func deviceRow(_ device: BluetoothDevice) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.hemoryBlue.opacity(0.2))
                    .frame(width: 40, height: 40)
                Image(systemName: "antenna.radiowaves.left.and.right.slash")
                    .font(.system(size: 16))
                    .foregroundColor(.hemoryBlue)
            }
            
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(HemoryFont.body())
                    .foregroundColor(.white)
                
                Text("信号强度: \(device.rssi) dBm")
                    .font(HemoryFont.small())
                    .foregroundColor(.hemoryGray500)
            }
            
            Spacer()
            
            Image(systemName: "chevron.right")
                .font(.system(size: 14))
                .foregroundColor(.hemoryGray600)
        }
        .padding(HemorySpacing.md)
        .contentShape(Rectangle())
    }
    
    // MARK: - Connecting Overlay
    private var connectingOverlay: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
            
            VStack(spacing: 20) {
                ProgressView()
                    .scaleEffect(1.5)
                    .tint(.hemoryBlue)
                
                Text("正在连接...")
                    .font(HemoryFont.headline(16))
                    .foregroundColor(.white)
            }
            .padding(40)
            .background(Color.hemoryGray800.opacity(0.95))
            .cornerRadius(HemoryRadius.lg)
        }
    }
    
    // MARK: - Helpers
    private func batteryColor(_ level: Int) -> Color {
        if level > 50 { return .hemoryGreen }
        if level > 20 { return .hemoryYellow }
        return .hemoryRed
    }
    
    private func formatStorage(used: Int, total: Int) -> String {
        let usedMB = Double(used) / 1024.0 / 1024.0
        let totalMB = Double(total) / 1024.0 / 1024.0
        return String(format: "%.1f / %.1f MB", usedMB, totalMB)
    }
}

#Preview {
    RecordingCardSettingsView(isPresented: .constant(true))
}
