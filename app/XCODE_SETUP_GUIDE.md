# Xcode 项目配置指南

## 📋 快速配置步骤

### 1️⃣ 添加新文件到 Xcode 项目

1. **打开 Xcode 项目**
   ```
   open Hemory.xcodeproj
   ```

2. **在项目导航器中找到 `Hemory Watch App` 组**

3. **添加新目录**（按顺序添加）：
   
   **方法 A：拖拽添加（推荐）**
   - 从 Finder 中拖拽以下文件夹到 Xcode 的 `Hemory Watch App` 组：
     - `Models/`
     - `Services/`
     - `ViewModels/`
     - `Views/`
     - `Intents/`
   - 在弹出的对话框中：
     - ✅ 勾选 "Copy items if needed"
     - ✅ 勾选 "Create groups"
     - ✅ 选择 Target: `Hemory Watch App`
     - 点击 "Finish"

   **方法 B：手动添加**
   - 右键点击 `Hemory Watch App` 组
   - 选择 "Add Files to 'Hemory'..."
   - 导航到 `Hemory Watch App/Models/`
   - 选择整个文件夹
   - 确保勾选正确的 Target
   - 重复以上步骤添加其他文件夹

4. **验证文件已添加**
   - 在项目导航器中应该看到新的文件夹结构
   - 点击任意 `.swift` 文件，右侧 File Inspector 中应该显示正确的 Target Membership

---

### 2️⃣ 移除旧文件引用（可选）

如果你决定删除旧文件，需要在 Xcode 中移除引用：

1. 在项目导航器中找到以下文件：
   - `ContentView.swift`
   - `WatchAudioService.swift`
   - `WaveformView.swift`

2. 右键点击文件 → 选择 "Delete"

3. 在弹出的对话框中选择：
   - **"Move to Trash"** - 如果你已经运行了清理脚本
   - **"Remove Reference"** - 如果你想保留文件但从项目中移除

---

### 3️⃣ 配置 Info.plist

1. **在项目导航器中找到 `Hemory Watch App/Info.plist`**

2. **添加麦克风权限**（如果还没有）：
   - 右键点击 Info.plist → "Open As" → "Source Code"
   - 添加以下内容：
   ```xml
   <key>NSMicrophoneUsageDescription</key>
   <string>Hemory needs microphone access to record your voice memories</string>
   ```

3. **添加 URL Scheme**（支持 Complication 深度链接）：
   ```xml
   <key>CFBundleURLTypes</key>
   <array>
       <dict>
           <key>CFBundleURLSchemes</key>
           <array>
               <string>himory</string>
           </array>
       </dict>
   </array>
   ```

4. **保存文件**

---

### 4️⃣ 配置 App Intents

1. **选择 Hemory Watch App Target**
   - 点击项目根节点
   - 在 TARGETS 列表中选择 "Hemory Watch App"

2. **检查 Deployment Target**
   - 在 "General" 标签页
   - 确保 "Minimum Deployments" 设置为 **watchOS 10.0** 或更高

3. **添加 App Intents 框架**（如果需要）
   - 切换到 "Frameworks, Libraries, and Embedded Content" 部分
   - 点击 "+" 按钮
   - 搜索 "AppIntents"
   - 添加 `AppIntents.framework`

4. **验证 App Intents 配置**
   - 打开 `Intents/HemoryShortcuts.swift`
   - 确保没有编译错误
   - 如果有 `@available(watchOS 10.0, *)` 警告，检查 Deployment Target

---

### 5️⃣ 编译和测试

1. **清理构建文件夹**
   ```
   Product → Clean Build Folder (Shift + Cmd + K)
   ```

2. **选择 Watch 模拟器或真机**
   - 在工具栏选择 "Hemory Watch App" scheme
   - 选择 Apple Watch 模拟器或配对的真机

3. **编译项目**
   ```
   Product → Build (Cmd + B)
   ```

4. **运行项目**
   ```
   Product → Run (Cmd + R)
   ```

5. **检查编译错误**
   - 如果有错误，通常是因为：
     - 文件没有正确添加到 Target
     - Info.plist 配置缺失
     - Deployment Target 版本过低

---

## 🧪 功能测试清单

### 基础功能
- [ ] 应用启动正常
- [ ] 显示呼吸光环界面
- [ ] 点击开始录音
- [ ] 长按 2 秒停止录音
- [ ] 录音时长过短提示（< 10 秒）
- [ ] 上滑显示录音列表

### 录音列表
- [ ] 显示所有录音
- [ ] 点击录音进入播放详情
- [ ] 滑动删除录音
- [ ] 同步状态显示正确

### 播放功能
- [ ] 播放/暂停控制
- [ ] 进度环显示正确
- [ ] 跳转 ±15 秒
- [ ] 删除录音

### 同步功能
- [ ] 点击同步按钮
- [ ] 显示同步进度
- [ ] 同步完成后显示勾选标记
- [ ] iPhone 可以接收文件

### 高级功能
- [ ] Complication 深度链接（himory://record）
- [ ] Action Button 触发录音（Watch Ultra）
- [ ] Siri 快捷指令
- [ ] Digital Crown 控制光晕旋转

### 安全机制
- [ ] 来电中断自动保存
- [ ] 低电量警告
- [ ] 低存储空间警告
- [ ] 崩溃后自动恢复录音

### 设置
- [ ] 打开设置页面
- [ ] 自动恢复开关工作正常
- [ ] 显示版本信息

---

## 🐛 常见问题排查

### 问题 1：编译错误 "Cannot find type 'Recording' in scope"
**原因**：Models 文件夹没有正确添加到 Target

**解决方案**：
1. 选择 `Recording.swift` 文件
2. 在右侧 File Inspector 中
3. 确保 "Target Membership" 中 `Hemory Watch App` 被勾选

---

### 问题 2：App Intents 不可用
**原因**：Deployment Target 版本过低

**解决方案**：
1. 选择 Hemory Watch App Target
2. General → Minimum Deployments
3. 设置为 watchOS 10.0 或更高

---

### 问题 3：麦克风权限被拒绝
**原因**：Info.plist 缺少权限描述

**解决方案**：
1. 检查 Info.plist 中是否有 `NSMicrophoneUsageDescription`
2. 如果没有，按照步骤 3 添加
3. 重新安装应用

---

### 问题 4：Complication 深度链接不工作
**原因**：URL Scheme 未配置

**解决方案**：
1. 检查 Info.plist 中的 `CFBundleURLTypes`
2. 确保包含 `himory` scheme
3. 重新安装应用

---

### 问题 5：文件同步失败
**原因**：WatchConnectivity 未正确配置

**解决方案**：
1. 确保 iPhone 应用也支持 WatchConnectivity
2. 检查 iPhone 和 Watch 是否配对
3. 查看 Xcode Console 日志

---

## 📱 Complication 配置（可选）

如果你想添加表盘复杂功能支持：

1. **创建 Complication**
   - 在 Xcode 中添加 Complication Extension
   - 配置 URL Scheme: `himory://record`

2. **测试 Complication**
   - 在 Watch 上长按表盘
   - 点击 "编辑"
   - 添加 Hemory 复杂功能
   - 点击复杂功能应该启动应用并开始录音

---

## 🎯 下一步优化建议

1. **性能优化**
   - 监控内存使用
   - 优化动画性能
   - 减少电池消耗

2. **用户体验**
   - 添加更多触觉反馈
   - 优化动画流畅度
   - 改进错误提示

3. **功能扩展**
   - 支持更多音频格式
   - 添加录音标签功能
   - 支持录音分享

---

## 📞 需要帮助？

如果遇到问题：
1. 查看 `WATCH_APP_MIGRATION_REPORT.md` 了解详细功能
2. 检查 Xcode Console 日志
3. 查看源代码注释
4. 参考 Apple 官方文档：
   - [WatchKit Programming Guide](https://developer.apple.com/documentation/watchkit)
   - [App Intents](https://developer.apple.com/documentation/appintents)
   - [AVFoundation](https://developer.apple.com/documentation/avfoundation)

---

**配置完成后，记得提交代码到 Git！**

```bash
cd /Users/bruce/git/hemorydesign/app
git add .
git commit -m "Migrate Hemory Watch App v4.0 with Breathing Aura interface"
```
