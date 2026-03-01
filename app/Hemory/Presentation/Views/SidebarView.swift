//
//  SidebarView.swift
//  Hemory
//
//  侧边栏 - 设备选择、设置入口
//

import SwiftUI

struct SidebarView: View {
    @Binding var isPresented: Bool
    var onOpenSettings: () -> Void = {}
    @ObservedObject private var devicePriorityService = DevicePriorityService.shared
    @ObservedObject private var debugMode = DebugModeManager.shared
    @State private var showRecordingCardFiles = false
    @State private var showIPhoneImportedFiles = false
    
    var body: some View {
        ZStack(alignment: .leading) {
            Color.black.opacity(0.5)
                .ignoresSafeArea()
                .onTapGesture { isPresented = false }
            
            sidebarContent
                .frame(width: 300)
                .background(Color.hemoryCard)
                .transition(.move(edge: .leading))
        }
        .animation(.spring(response: 0.3), value: isPresented)
    }
    
    private var sidebarContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header with User Profile
            userProfileHeader
            
            // Stats Row
            statsRow
            
            Divider().background(Color.hemoryGray700)
            
            // Device Section
            deviceSection
            
            Divider().background(Color.hemoryGray700)
            
            // Menu Items
            menuSection
            
            Spacer()
            
            // Footer
            footerSection
        }
    }
    
    // MARK: - User Profile Header
    private var userProfileHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                // Avatar
                ZStack {
                    Circle()
                        .fill(LinearGradient.hemoryPrimaryGradient)
                        .frame(width: 72, height: 72)
                    Text("H")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundColor(.white)
                    
                    // Online indicator
                    Circle()
                        .fill(Color.hemoryGreen)
                        .frame(width: 14, height: 14)
                        .overlay(Circle().stroke(Color.hemoryCard, lineWidth: 2))
                        .offset(x: 26, y: 26)
                }
                
                Spacer()
                
                Button { isPresented = false } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16))
                        .foregroundColor(.hemoryGray400)
                        .frame(width: 32, height: 32)
                }
            }
            .padding(HemorySpacing.lg)
            .padding(.top, 40)
            
            // User Info
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Hemory")
                        .font(HemoryFont.title(22))
                        .foregroundColor(.white)
                    
                    // PRO Badge 🧪
                    HStack(spacing: 4) {
                        Image(systemName: "crown.fill")
                            .font(.system(size: 10))
                            .foregroundColor(.hemoryYellow)
                        Text("PRO 🧪")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(LinearGradient.hemoryPrimaryGradient)
                    .cornerRadius(HemoryRadius.sm)
                }
                
                Text("ID: 8829_XP 🧪")
                    .font(HemoryFont.small())
                    .foregroundColor(.hemoryGray500)
            }
            .padding(.horizontal, HemorySpacing.lg)
            .padding(.bottom, HemorySpacing.md)
        }
    }
    
    // MARK: - Stats Row
    private var statsRow: some View {
        HStack {
            StatItem(value: "156", label: "会话 🧪")
            Divider().frame(height: 30).background(Color.hemoryGray700)
            StatItem(value: "42h", label: "时长 🧪")
            Divider().frame(height: 30).background(Color.hemoryGray700)
            StatItem(value: "62%", label: "额度 🧪", valueColor: .hemoryBlue)
        }
        .padding(.horizontal, HemorySpacing.lg)
        .padding(.vertical, HemorySpacing.md)
    }
    
    // MARK: - Device Section
    private var deviceSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: "mic.fill")
                    .font(.system(size: 12))
                    .foregroundColor(.hemoryGray400)
                Text("优先录音设备")
                    .font(HemoryFont.small())
                    .foregroundColor(.hemoryGray400)
                Spacer()
                Text("长按拖动")
                    .font(HemoryFont.small())
                    .foregroundColor(.hemoryGray600)
            }
            .padding(.horizontal, HemorySpacing.lg)
            .padding(.top, HemorySpacing.md)
            .padding(.bottom, HemorySpacing.sm)
            
            ReorderableDeviceList(
                devices: $devicePriorityService.devices,
                onReorder: { devicePriorityService.saveDeviceOrder() },
                onTap: { device in handleDeviceTap(device) }
            )
        }
        .padding(.bottom, HemorySpacing.md)
        .fullScreenCover(isPresented: $showRecordingCardFiles) {
            RecordingCardFilesView(isPresented: $showRecordingCardFiles)
        }
        .fullScreenCover(isPresented: $showIPhoneImportedFiles) {
            iPhoneRecordingsView(isPresented: $showIPhoneImportedFiles)
        }
    }
    
    private func handleDeviceTap(_ device: DeviceItem) {
        switch device.id {
        case "card":
            showRecordingCardFiles = true
        case "iphone":
            showIPhoneImportedFiles = true
        default:
            break
        }
    }
    
    // MARK: - Menu Section
    private var menuSection: some View {
        VStack(spacing: 0) {
            Text("账户与设置")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray600)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, HemorySpacing.lg)
                .padding(.top, HemorySpacing.md)
                .padding(.bottom, HemorySpacing.sm)
            
            MenuItem(icon: "person.fill", title: "个人资料 🧪") { }
            MenuItem(icon: "gear", title: "设置") {
                isPresented = false
                onOpenSettings()
            }
            MenuItem(icon: "creditcard.fill", title: "订阅 🧪") { }
            
            Text("其他")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray600)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, HemorySpacing.lg)
                .padding(.top, HemorySpacing.md)
                .padding(.bottom, HemorySpacing.sm)
            
            MenuItem(icon: "questionmark.circle.fill", title: "反馈 🧪") { }
            
            Toggle(isOn: $debugMode.isEnabled) {
                HStack(spacing: 12) {
                    Image(systemName: "ladybug.fill")
                        .font(.system(size: 18))
                        .foregroundColor(.hemoryGray500)
                        .frame(width: 24)
                    Text("Debug 模式")
                        .font(HemoryFont.body())
                        .foregroundColor(.hemoryGray400)
                }
            }
            .tint(.hemoryBlue)
            .padding(.horizontal, HemorySpacing.lg)
            .padding(.vertical, 12)
        }
    }
    
    // MARK: - Footer Section
    private var footerSection: some View {
        VStack(spacing: HemorySpacing.md) {
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
            let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
            Text("Hemory v\(version) (Build \(build))")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray700)
        }
        .padding(HemorySpacing.lg)
    }
}

// MARK: - Stat Item
struct StatItem: View {
    let value: String
    let label: String
    var valueColor: Color = .white
    
    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(HemoryFont.headline())
                .foregroundColor(valueColor)
            Text(label)
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray500)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Reorderable Device List
struct ReorderableDeviceList: View {
    @Binding var devices: [DeviceItem]
    let onReorder: () -> Void
    let onTap: (DeviceItem) -> Void
    
    @State private var draggingItem: DeviceItem?
    @State private var dragOffset: CGFloat = 0
    
    var body: some View {
        VStack(spacing: 0) {
            ForEach(devices) { device in
                ReorderableDeviceRow(
                    device: device,
                    isDragging: draggingItem?.id == device.id,
                    dragOffset: draggingItem?.id == device.id ? dragOffset : 0,
                    onTap: { onTap(device) },
                    onDragChanged: { value in
                        if draggingItem == nil {
                            draggingItem = device
                            let generator = UIImpactFeedbackGenerator(style: .medium)
                            generator.impactOccurred()
                        }
                        dragOffset = value.translation.height
                        checkForReorder(device: device)
                    },
                    onDragEnded: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            draggingItem = nil
                            dragOffset = 0
                        }
                        onReorder()
                    }
                )
                .zIndex(draggingItem?.id == device.id ? 1 : 0)
            }
        }
    }
    
    private func checkForReorder(device: DeviceItem) {
        guard let currentIndex = devices.firstIndex(where: { $0.id == device.id }) else { return }
        
        let rowHeight: CGFloat = 48
        let threshold = rowHeight * 0.6
        
        if dragOffset > threshold && currentIndex < devices.count - 1 {
            withAnimation(.easeInOut(duration: 0.2)) {
                devices.swapAt(currentIndex, currentIndex + 1)
            }
            dragOffset -= rowHeight
            let generator = UIImpactFeedbackGenerator(style: .light)
            generator.impactOccurred()
        } else if dragOffset < -threshold && currentIndex > 0 {
            withAnimation(.easeInOut(duration: 0.2)) {
                devices.swapAt(currentIndex, currentIndex - 1)
            }
            dragOffset += rowHeight
            let generator = UIImpactFeedbackGenerator(style: .light)
            generator.impactOccurred()
        }
    }
}

// MARK: - Reorderable Device Row
struct ReorderableDeviceRow: View {
    let device: DeviceItem
    let isDragging: Bool
    let dragOffset: CGFloat
    let onTap: () -> Void
    let onDragChanged: (DragGesture.Value) -> Void
    let onDragEnded: () -> Void
    
    var body: some View {
        HStack(spacing: 12) {
            // 拖拽手柄 - 直接响应拖拽
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 14))
                .foregroundColor(isDragging ? .hemoryBlue : .hemoryGray600)
                .frame(width: 30, height: 44)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture()
                        .onChanged(onDragChanged)
                        .onEnded { _ in onDragEnded() }
                )
            
            // 点击区域
            Button(action: onTap) {
                HStack(spacing: 12) {
                    Image(systemName: device.icon)
                        .font(.system(size: 18))
                        .foregroundColor(isDragging ? .hemoryBlue : .hemoryGray500)
                        .frame(width: 24)
                    Text(device.name)
                        .font(HemoryFont.body())
                        .foregroundColor(isDragging ? .white : .hemoryGray400)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12))
                        .foregroundColor(.hemoryGray600)
                }
            }
        }
        .padding(.leading, HemorySpacing.md)
        .padding(.trailing, HemorySpacing.lg)
        .padding(.vertical, 2)
        .background(isDragging ? Color.hemoryBlue.opacity(0.15) : Color.clear)
        .cornerRadius(HemoryRadius.sm)
        .offset(y: dragOffset)
        .scaleEffect(isDragging ? 1.02 : 1.0)
        .shadow(color: isDragging ? Color.black.opacity(0.2) : Color.clear, radius: 8, y: 4)
    }
}

// MARK: - Draggable Device Row (Legacy - kept for reference)
struct DraggableDeviceRow: View {
    let device: DeviceItem
    let onTap: () -> Void
    let onDrag: () -> Void
    let onDrop: (DeviceItem) -> Void
    
    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 14))
                    .foregroundColor(.hemoryGray600)
                Image(systemName: device.icon)
                    .font(.system(size: 18))
                    .foregroundColor(.hemoryGray500)
                    .frame(width: 24)
                Text(device.name)
                    .font(HemoryFont.body())
                    .foregroundColor(.hemoryGray400)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12))
                    .foregroundColor(.hemoryGray600)
            }
            .padding(.horizontal, HemorySpacing.lg)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .draggable(device) {
            // 拖拽预览
            HStack(spacing: 12) {
                Image(systemName: device.icon)
                    .font(.system(size: 18))
                    .foregroundColor(.hemoryBlue)
                Text(device.name)
                    .font(HemoryFont.body())
                    .foregroundColor(.white)
            }
            .padding(.horizontal, HemorySpacing.md)
            .padding(.vertical, 8)
            .background(Color.hemoryBlue.opacity(0.8))
            .cornerRadius(HemoryRadius.sm)
            .onAppear { onDrag() }
        }
        .dropDestination(for: DeviceItem.self) { items, _ in
            guard let droppedDevice = items.first else { return false }
            onDrop(droppedDevice)
            return true
        }
    }
}

// MARK: - Device Row
struct DeviceRow: View {
    let name: String
    let icon: String
    let isSelected: Bool
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .foregroundColor(isSelected ? .hemoryBlue : .hemoryGray500)
                    .frame(width: 24)
                Text(name)
                    .font(HemoryFont.body())
                    .foregroundColor(isSelected ? .white : .hemoryGray400)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14))
                        .foregroundColor(.hemoryBlue)
                }
            }
            .padding(.horizontal, HemorySpacing.lg)
            .padding(.vertical, 12)
            .background(isSelected ? Color.hemoryBlue.opacity(0.1) : Color.clear)
        }
    }
}

// MARK: - Menu Item
struct MenuItem: View {
    let icon: String
    let title: String
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .foregroundColor(.hemoryGray500)
                    .frame(width: 24)
                Text(title)
                    .font(HemoryFont.body())
                    .foregroundColor(.hemoryGray400)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12))
                    .foregroundColor(.hemoryGray600)
            }
            .padding(.horizontal, HemorySpacing.lg)
            .padding(.vertical, 12)
        }
    }
}

#Preview {
    SidebarView(isPresented: .constant(true))
}
