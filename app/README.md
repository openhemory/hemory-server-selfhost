# Hemory

智能音频记录与管理系统 - iOS & watchOS 应用

## 功能特性

### iOS 应用
- **音频录制** - 支持本地录音和蓝牙录音卡
- **语音转写** - 自动将录音转换为文字
- **AI 分析** - 智能摘要和话题提取
- **日历集成** - 与系统日历同步，关联录音与事件
- **声纹识别** - 识别不同说话人
- **Watch 同步** - 与 Apple Watch 双向同步录音文件

### watchOS 应用
- **呼吸光环界面** - 土星月球主题设计，沉浸式录音体验
- **快速录音** - 点击开始，长按停止
- **Complication 支持** - 表盘快捷启动
- **Siri 快捷指令** - 语音控制录音
- **自动同步** - 录音完成后自动传输到 iPhone

### Watch Widget
- 表盘小组件，快速查看录音状态

## 项目结构

```
Hemory/
├── Core/                    # 核心配置
│   └── Config/             # 环境配置
├── Data/
│   └── Services/           # 业务服务
│       ├── TaskQueue/      # 后台任务队列
│       ├── BluetoothManager.swift
│       ├── WatchConnectivityService.swift
│       ├── TranscriptionService.swift
│       └── ...
├── Domain/                  # 领域模型
├── Presentation/
│   ├── Theme/              # 设计系统
│   ├── ViewModels/         # 视图模型
│   └── Views/              # UI 视图
│       ├── HomeView.swift
│       ├── CalendarView.swift
│       ├── WatchSyncView.swift
│       └── ...
├── SDK/                     # 第三方库
│   ├── libopus.a           # Opus 音频编码
│   └── libopus_processor.a
└── Resources/              # 资源文件

Hemory Watch App/
├── Models/                 # 数据模型
├── Services/               # Watch 服务
├── ViewModels/             # 视图模型
├── Views/                  # UI 视图
│   ├── BreathingAuraView.swift
│   ├── MemoriesListView.swift
│   └── ...
└── Intents/                # Siri 快捷指令

Hemory Watch Widget/        # 表盘小组件
```

## 技术栈

- **语言**: Swift 5.9+
- **UI 框架**: SwiftUI
- **最低版本**: iOS 17.0 / watchOS 10.0
- **架构**: MVVM + Clean Architecture
- **通信**: WatchConnectivity
- **音频**: AVFoundation, Opus

## 开发环境

- Xcode 15.0+
- macOS Sonoma 14.0+

## 构建运行

1. 打开 `Hemory.xcodeproj`
2. 选择目标设备（iPhone 或 Apple Watch）
3. 点击运行 (⌘R)

## 许可证

Private - All Rights Reserved
