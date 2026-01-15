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
    @State private var selectedDevice: String = "card"
    @State private var showRecordingCardFiles = false
    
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
                    Text("A")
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
                    Text("Alex Chen")
                        .font(HemoryFont.title(22))
                        .foregroundColor(.white)
                    
                    // PRO Badge
                    HStack(spacing: 4) {
                        Image(systemName: "crown.fill")
                            .font(.system(size: 10))
                            .foregroundColor(.hemoryYellow)
                        Text("PRO")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(LinearGradient.hemoryPrimaryGradient)
                    .cornerRadius(HemoryRadius.sm)
                }
                
                Text("ID: 8829_XP")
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
            StatItem(value: "156", label: "会话")
            Divider().frame(height: 30).background(Color.hemoryGray700)
            StatItem(value: "42h", label: "时长")
            Divider().frame(height: 30).background(Color.hemoryGray700)
            StatItem(value: "62%", label: "额度使用", valueColor: .hemoryBlue)
        }
        .padding(.horizontal, HemorySpacing.lg)
        .padding(.vertical, HemorySpacing.md)
    }
    
    // MARK: - Device Section
    private var deviceSection: some View {
        VStack(alignment: .leading, spacing: HemorySpacing.sm) {
            HStack {
                Image(systemName: "mic.fill")
                    .font(.system(size: 12))
                    .foregroundColor(.hemoryGray400)
                Text("优先录音设备")
                    .font(HemoryFont.small())
                    .foregroundColor(.hemoryGray400)
            }
            .padding(.horizontal, HemorySpacing.lg)
            .padding(.top, HemorySpacing.md)
            
            DeviceRow(name: "录音卡", icon: "mic.fill", isSelected: selectedDevice == "card") {
                selectedDevice = "card"
                showRecordingCardFiles = true
            }
            DeviceRow(name: "手机", icon: "iphone", isSelected: selectedDevice == "phone") {
                selectedDevice = "phone"
            }
            DeviceRow(name: "手表", icon: "applewatch", isSelected: selectedDevice == "watch") {
                selectedDevice = "watch"
            }
        }
        .padding(.bottom, HemorySpacing.md)
        .fullScreenCover(isPresented: $showRecordingCardFiles) {
            RecordingCardFilesView(isPresented: $showRecordingCardFiles)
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
            
            MenuItem(icon: "person.fill", title: "个人资料") { }
            MenuItem(icon: "gear", title: "通用设置") {
                isPresented = false
                onOpenSettings()
            }
            MenuItem(icon: "creditcard.fill", title: "订阅管理") { }
            
            Text("其他")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray600)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, HemorySpacing.lg)
                .padding(.top, HemorySpacing.md)
                .padding(.bottom, HemorySpacing.sm)
            
            MenuItem(icon: "questionmark.circle.fill", title: "帮助与反馈") { }
        }
    }
    
    // MARK: - Footer Section
    private var footerSection: some View {
        VStack(spacing: HemorySpacing.md) {
            Text("Hemory v2.0.4 (Build 392)")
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
