# 日历功能更新总结

## 🔧 修复的问题

### 日历源列表点击无反应
**问题**: 在日历源列表中点击日历项无法选择/取消选择

**原因**: 在 `List` 中使用 `Button` 会导致点击事件冲突

**解决方案**:
- 将 `Button` 改为 `HStack` + `onTapGesture`
- 添加 `.contentShape(Rectangle())` 确保整行可点击
- 现在点击日历行可以正常选择/取消选择

**修改文件**: `CalendarSourceView.swift`

---

## 🆕 新增功能

### 添加日历源功能

支持从链接订阅日历，包括：
- ✅ iCloud 日历
- ✅ Google Calendar
- ✅ Outlook 日历
- ✅ 任何标准 ICS 格式

### 功能特性

#### 1. 智能链接检测
- 自动识别日历类型（iCloud/Google/Outlook/ICS）
- 显示对应的图标和颜色
- 实时反馈链接格式

#### 2. 自定义设置
- 自定义日历名称（可选）
- 选择日历显示颜色
- ColorPicker 颜色选择器

#### 3. 格式说明
- 显示支持的日历格式
- 每种格式的示例链接
- 清晰的图标标识

#### 4. 智能引导
- 自动复制链接到剪贴板
- 提供详细的添加步骤
- 可直接打开系统设置

---

## 📦 新增文件

### AddCalendarSourceView.swift (335 行)
**位置**: `Hemory/Views/Calendar/AddCalendarSourceView.swift`

**包含组件**:
- `AddCalendarSourceView` - 主视图
- `FormatRow` - 格式说明行
- `AddCalendarViewModel` - 视图模型
- `CalendarSubscriptionError` - 错误类型

**功能**:
- 日历链接输入和验证
- 自动检测日历类型
- 自定义日历名称和颜色
- 支持的格式说明
- 引导用户添加订阅

---

## 🔄 更新的文件

### CalendarSourceView.swift
**更新内容**:
1. 修复 `CalendarRow` 点击问题
   - 移除 `Button` 包装
   - 使用 `onTapGesture` 处理点击
   - 添加 `.contentShape(Rectangle())`

2. 添加"添加日历"按钮
   - 在导航栏右上角添加 "+" 按钮
   - 点击打开 `AddCalendarSourceView`

3. 集成新视图
   - 添加 `showingAddCalendar` 状态
   - 使用 `.sheet` 展示添加界面

---

## ⚠️ iOS 限制说明

由于 iOS 系统限制，EventKit API **不支持直接添加订阅日历**。

### 应用的处理方式

1. ✅ 验证日历链接格式
2. ✅ 自动复制链接到剪贴板
3. ✅ 显示详细的添加步骤
4. ✅ 提供"打开设置"按钮

### 用户需要的操作

1. 打开"设置" > "日历" > "账户"
2. 点击"添加账户" > "其他"
3. 选择"添加已订阅的日历"
4. 粘贴链接（已自动复制到剪贴板）

这是 iOS 系统的限制，所有第三方应用都需要通过系统设置来添加订阅日历。

---

## 🚀 使用方法

### 选择日历源
1. 打开日历管理界面
2. 点击日历行进行选择/取消选择
3. 支持多选
4. 点击"全选"/"取消全选"快速操作

### 添加订阅日历
1. 点击右上角的 "+" 按钮
2. 粘贴日历订阅链接
3. （可选）自定义名称和颜色
4. 点击"添加日历"
5. 按照提示在系统设置中完成添加

---

## 📝 支持的链接格式

### iCloud 日历
```
webcal://p01-caldav.icloud.com/published/2/...
https://p01-caldav.icloud.com/published/2/...
```

### Google Calendar
```
https://calendar.google.com/calendar/ical/[calendar-id]/public/basic.ics
```

### Outlook 日历
```
https://outlook.office365.com/owa/calendar/[calendar-id]/calendar.ics
https://outlook.live.com/owa/calendar/[calendar-id]/calendar.ics
```

### 通用 ICS
```
https://example.com/calendar.ics
http://example.com/events.ics
```

**注意**: `webcal://` 协议会自动转换为 `https://`

---

## 💡 使用示例

### 添加 Google Calendar

1. 在 Google Calendar 网页版中：
   - 点击要分享的日历旁边的三个点
   - 选择"设置和共享"
   - 滚动到"集成日历"部分
   - 复制"秘密地址 (iCal 格式)"链接

2. 在 Hemory 应用中：
   - 打开日历管理
   - 点击右上角 "+" 按钮
   - 粘贴链接
   - 点击"添加日历"
   - 按照提示完成添加

### 添加 iCloud 日历

1. 在 iCloud.com 日历中：
   - 点击要分享的日历旁边的分享图标
   - 勾选"公开日历"
   - 复制链接

2. 在 Hemory 应用中：
   - 打开日历管理
   - 点击右上角 "+" 按钮
   - 粘贴链接
   - 点击"添加日历"
   - 按照提示完成添加

### 添加 Outlook 日历

1. 在 Outlook 网页版中：
   - 右键点击要分享的日历
   - 选择"共享和权限"
   - 选择"发布此日历"
   - 复制 ICS 链接

2. 在 Hemory 应用中：
   - 打开日历管理
   - 点击右上角 "+" 按钮
   - 粘贴链接
   - 点击"添加日历"
   - 按照提示完成添加

---

## 🎨 界面预览

### 日历源列表
- 显示所有可用日历
- 日历颜色指示器
- 日历来源标签
- 选中状态图标
- 点击选择/取消选择

### 添加日历界面
- 日历链接输入框
- 自动检测的日历类型
- 自定义名称输入
- 颜色选择器
- 支持格式说明
- 添加按钮

---

## 📚 技术实现

### 链接验证
```swift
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
```

### 类型检测
```swift
func detectCalendarType() {
    let url = calendarURL.lowercased()
    
    if url.contains("icloud.com") {
        detectedType = "iCloud 日历"
        typeIcon = "cloud.fill"
        typeColor = .blue
    } else if url.contains("google.com") {
        detectedType = "Google Calendar"
        typeIcon = "g.circle.fill"
        typeColor = .red
    } else if url.contains("outlook") || url.contains("office365") {
        detectedType = "Outlook 日历"
        typeIcon = "envelope.circle.fill"
        typeColor = .orange
    } else if url.hasSuffix(".ics") {
        detectedType = "ICS 订阅"
        typeIcon = "link.circle.fill"
        typeColor = .green
    }
}
```

---

## 📝 下一步操作

### 1. 在 Xcode 中添加新文件

```bash
# 文件位置
Hemory/Views/Calendar/AddCalendarSourceView.swift
```

**步骤**:
1. 打开 Xcode 项目
2. 右键点击 `Hemory/Views/Calendar` 文件夹
3. 选择 "Add Files to Hemory..."
4. 选择 `AddCalendarSourceView.swift`
5. 确保勾选 "Hemory" target
6. 点击 "Add"

### 2. 编译并测试

**推荐**: 在真机上测试（避免 libopus 架构问题）

**测试项目**:
- ✅ 日历源列表点击选择
- ✅ 多选功能
- ✅ 全选/取消全选
- ✅ 添加日历按钮
- ✅ 链接格式检测
- ✅ 添加流程引导

### 3. 用户测试

**测试场景**:
1. 添加 Google Calendar 订阅
2. 添加 iCloud 公开日历
3. 添加 Outlook 日历
4. 测试无效链接处理
5. 测试自定义名称和颜色

---

## 🎊 总结

### 已完成
✅ 修复日历源点击无反应问题  
✅ 添加从链接订阅日历功能  
✅ 支持 iCloud、Google、Outlook 等主流日历  
✅ 自动检测日历类型  
✅ 智能引导用户完成添加  
✅ 自定义日历名称和颜色  

### 文件清单
- `CalendarSourceView.swift` (已更新)
- `AddCalendarSourceView.swift` (新增 335 行)

### 代码统计
- 新增代码: ~335 行
- 修改代码: ~20 行
- 总计: ~355 行

---

**更新日期**: 2026-01-21  
**版本**: v1.1
