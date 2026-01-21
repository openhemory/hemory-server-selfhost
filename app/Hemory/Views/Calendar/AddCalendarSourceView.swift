//
//  AddCalendarSourceView.swift
//  Hemory
//
//  添加日历源视图 - 支持从链接订阅日历
//

import SwiftUI
import EventKit

struct AddCalendarSourceView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = AddCalendarViewModel()
    
    var body: some View {
        NavigationView {
            Form {
                // 日历链接输入
                Section {
                    TextField("粘贴日历链接", text: $viewModel.calendarURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    
                    if !viewModel.detectedType.isEmpty {
                        HStack {
                            Image(systemName: viewModel.typeIcon)
                                .foregroundColor(viewModel.typeColor)
                            Text("检测到: \(viewModel.detectedType)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                } header: {
                    Text("日历链接")
                } footer: {
                    Text("支持 iCloud、Google Calendar、Outlook 等日历订阅链接")
                }
                
                // 日历名称
                Section {
                    TextField("日历名称（可选）", text: $viewModel.calendarName)
                } header: {
                    Text("自定义名称")
                } footer: {
                    Text("留空将使用日历的默认名称")
                }
                
                // 日历颜色
                Section {
                    ColorPicker("日历颜色", selection: $viewModel.calendarColor)
                } header: {
                    Text("显示颜色")
                }
                
                // 支持的格式说明
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        FormatRow(
                            icon: "cloud",
                            color: .blue,
                            title: "iCloud",
                            example: "webcal://p01-caldav.icloud.com/..."
                        )
                        
                        Divider()
                        
                        FormatRow(
                            icon: "g.circle.fill",
                            color: .red,
                            title: "Google Calendar",
                            example: "https://calendar.google.com/calendar/ical/..."
                        )
                        
                        Divider()
                        
                        FormatRow(
                            icon: "envelope.circle.fill",
                            color: .orange,
                            title: "Outlook",
                            example: "https://outlook.office365.com/owa/calendar/..."
                        )
                        
                        Divider()
                        
                        FormatRow(
                            icon: "link.circle.fill",
                            color: .green,
                            title: "ICS 文件",
                            example: "https://example.com/calendar.ics"
                        )
                    }
                } header: {
                    Text("支持的格式")
                }
                
                // 添加按钮
                Section {
                    Button(action: {
                        Task {
                            await viewModel.addCalendar()
                            if viewModel.isSuccess {
                                dismiss()
                            }
                        }
                    }) {
                        HStack {
                            Spacer()
                            if viewModel.isLoading {
                                ProgressView()
                                    .progressViewStyle(CircularProgressViewStyle())
                            } else {
                                Text("添加日历")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(viewModel.calendarURL.isEmpty || viewModel.isLoading)
                }
            }
            .navigationTitle("添加日历源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") {
                        dismiss()
                    }
                }
            }
            .alert("添加订阅日历", isPresented: $viewModel.showError) {
                Button("打开设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                Button("取消", role: .cancel) { }
            } message: {
                Text(viewModel.errorMessage)
            }
            .alert("成功", isPresented: $viewModel.showSuccess) {
                Button("确定") {
                    dismiss()
                }
            } message: {
                Text("日历已成功添加到系统日历")
            }
        }
    }
}

// MARK: - Format Row

struct FormatRow: View {
    let icon: String
    let color: Color
    let title: String
    let example: String
    
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundColor(color)
                .frame(width: 30)
            
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline)
                    .fontWeight(.medium)
                
                Text(example)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - View Model

@MainActor
class AddCalendarViewModel: ObservableObject {
    @Published var calendarURL: String = "" {
        didSet {
            detectCalendarType()
        }
    }
    @Published var calendarName: String = ""
    @Published var calendarColor: Color = .blue
    @Published var isLoading: Bool = false
    @Published var showError: Bool = false
    @Published var showSuccess: Bool = false
    @Published var errorMessage: String = ""
    @Published var isSuccess: Bool = false
    @Published var detectedType: String = ""
    @Published var typeIcon: String = "link.circle"
    @Published var typeColor: Color = .gray
    
    private let eventStore = EKEventStore()
    
    func detectCalendarType() {
        let url = calendarURL.lowercased()
        
        if url.contains("icloud.com") {
            detectedType = "iCloud 日历"
            typeIcon = "cloud.fill"
            typeColor = .blue
        } else if url.contains("google.com") || url.contains("calendar.google") {
            detectedType = "Google Calendar"
            typeIcon = "g.circle.fill"
            typeColor = .red
        } else if url.contains("outlook") || url.contains("office365") || url.contains("live.com") {
            detectedType = "Outlook 日历"
            typeIcon = "envelope.circle.fill"
            typeColor = .orange
        } else if url.hasSuffix(".ics") || url.contains("webcal://") {
            detectedType = "ICS 订阅"
            typeIcon = "link.circle.fill"
            typeColor = .green
        } else if !url.isEmpty {
            detectedType = "未知格式"
            typeIcon = "questionmark.circle"
            typeColor = .gray
        } else {
            detectedType = ""
        }
    }
    
    func addCalendar() async {
        isLoading = true
        errorMessage = ""
        
        do {
            // 验证 URL
            guard let url = normalizeURL(calendarURL) else {
                throw CalendarSubscriptionError.invalidURL
            }
            
            // 请求权限
            let granted = try await requestCalendarAccess()
            guard granted else {
                throw CalendarSubscriptionError.permissionDenied
            }
            
            // 创建订阅日历
            try await createSubscribedCalendar(url: url)
            
            isSuccess = true
            showSuccess = true
            
        } catch let error as CalendarSubscriptionError {
            errorMessage = error.localizedDescription
            showError = true
        } catch {
            errorMessage = "添加日历失败: \(error.localizedDescription)"
            showError = true
        }
        
        isLoading = false
    }
    
    private func normalizeURL(_ urlString: String) -> URL? {
        var normalized = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // 转换 webcal:// 为 https://
        if normalized.hasPrefix("webcal://") {
            normalized = normalized.replacingOccurrences(of: "webcal://", with: "https://")
        }
        
        // 确保有协议
        if !normalized.hasPrefix("http://") && !normalized.hasPrefix("https://") {
            normalized = "https://" + normalized
        }
        
        return URL(string: normalized)
    }
    
    private func requestCalendarAccess() async throws -> Bool {
        if #available(iOS 17.0, *) {
            return try await eventStore.requestFullAccessToEvents()
        } else {
            return try await eventStore.requestAccess(to: .event)
        }
    }
    
    private func createSubscribedCalendar(url: URL) async throws {
        // 复制链接到剪贴板
        UIPasteboard.general.string = url.absoluteString
        
        // iOS 不直接支持通过 EventKit API 添加订阅日历
        // 需要引导用户通过系统设置添加
        throw CalendarSubscriptionError.needsSystemSettings(url: url)
    }
}

// MARK: - Errors

enum CalendarSubscriptionError: LocalizedError {
    case invalidURL
    case permissionDenied
    case noCalendarSource
    case needsSystemSettings(url: URL)
    
    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "无效的日历链接"
        case .permissionDenied:
            return "需要日历访问权限"
        case .noCalendarSource:
            return "找不到可用的日历源"
        case .needsSystemSettings(let url):
            return """
            iOS 需要通过系统设置添加订阅日历。
            
            请按以下步骤操作：
            1. 打开"设置" > "日历" > "账户"
            2. 点击"添加账户" > "其他"
            3. 选择"添加已订阅的日历"
            4. 粘贴链接: \(url.absoluteString)
            
            链接已复制到剪贴板。
            """
        }
    }
}

// MARK: - Preview

#Preview {
    AddCalendarSourceView()
}
