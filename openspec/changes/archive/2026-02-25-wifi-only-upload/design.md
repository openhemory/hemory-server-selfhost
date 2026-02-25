## Context

当前 VaultUploader 使用 `NWPathMonitor` 监控网络状态，仅判断 `path.status == .satisfied`（有网/无网），不区分 Wi-Fi 与蜂窝。所有网络类型下均自动上传。部分用户希望控制蜂窝流量消耗。

涉及三个文件：
- `VaultUploader.swift` — 上传队列核心逻辑 + 网络监控
- `AuraSettingsView.swift` — Watch App 设置界面
- `MemoriesListView.swift` — 录音列表 + 手动 Upload 按钮

## Goals / Non-Goals

**Goals:**
- 用户可在 Settings 中开关 "Wi-Fi Only" 控制自动上传的网络策略
- 开启后，蜂窝网络下自动上传暂停，Wi-Fi 恢复后自动继续
- 手动点击 Upload 按钮时，蜂窝环境下弹出确认，用户确认后本次允许蜂窝上传
- 默认关闭（不影响现有用户体验）

**Non-Goals:**
- 不区分 Wi-Fi 计量/非计量网络（`path.isExpensive` 不作为判断条件）
- 不限制手动上传的流量大小或频率
- 不涉及 iPhone 端或服务端改动

## Decisions

### Decision 1: 使用 `NWPath.isExpensive` 判断网络费用类型

在 `NWPathMonitor.pathUpdateHandler` 中，通过 `path.isExpensive` 判断当前是否为计费网络（蜂窝/个人热点）。`isWiFi = !path.isExpensive`。

**理由：** watchOS 有三种网络路径：Watch 直连 Wi-Fi、蓝牙代理 iPhone 网络、Watch 直连蜂窝。`path.usesInterfaceType(.wifi)` 在蓝牙代理场景下不可靠——即使 iPhone 连着 Wi-Fi，手表端也可能报告非 Wi-Fi 接口。而 `path.isExpensive` 在所有场景下都能正确反映实际流量成本：
- Watch 直连 Wi-Fi → `isExpensive == false` ✓
- 蓝牙代理 + iPhone Wi-Fi → `isExpensive == false` ✓
- 蓝牙代理 + iPhone 蜂窝 → `isExpensive == true` ✓
- Watch 直连蜂窝 → `isExpensive == true` ✓
- 个人热点 → `isExpensive == true` ✓

**替代方案：** 使用 `path.usesInterfaceType(.wifi)` 判断。但在蓝牙代理 iPhone Wi-Fi 场景下可能误判为非 Wi-Fi，导致不必要地阻止上传。

### Decision 2: 设置项使用 `@AppStorage("wifiOnlyUpload")` 持久化

与现有 `autoResumeAfterInterruption` 保持一致的持久化方式。VaultUploader 通过 `UserDefaults.standard.bool(forKey:)` 读取。

**理由：** 简单直接，Watch App 已有此模式。无需引入新的存储机制。

### Decision 3: 一次性蜂窝放行标志 `allowCellularOnce`

VaultUploader 新增 `allowCellularOnce: Bool` 属性（非持久化，内存中）。手动上传确认后设为 `true`，队列处理完毕（队列清空或网络变化）后自动重置为 `false`。

**理由：** 用户手动确认的意图是"这一次允许"，不应永久改变设置。使用内存标志而非修改 UserDefaults，语义更清晰，且 App 重启后自动恢复为用户设定的策略。

**重置时机：**
- `processNextItem()` 发现队列为空时重置
- `pathUpdateHandler` 检测到网络切换到 Wi-Fi 时重置（已不需要放行）

### Decision 4: VaultUploader 新增 `@Published isWiFi: Bool` 属性

在 `pathUpdateHandler` 中同步更新 `isWiFi`，供 MemoriesListView 判断是否需要弹出蜂窝确认弹窗。

**理由：** MemoriesListView 已经 `@ObservedObject` 监听 VaultUploader，新增一个 published 属性即可驱动 UI，无需额外的网络监控实例。

### Decision 5: 蜂窝确认弹窗使用 SwiftUI `.alert` modifier

在 MemoriesListView 中，Upload 按钮点击时检查 `wifiOnlyUpload && !uploader.isWiFi`，满足条件则设置 `@State showCellularAlert = true` 触发 `.alert`。

**理由：** watchOS 原生 `.alert` 简洁轻量，符合 Watch App 交互规范。两个按钮："Continue"（确认蜂窝上传）和 "Cancel"。

## Risks / Trade-offs

- **[Risk] NWPathMonitor 延迟** — 网络类型切换后 `pathUpdateHandler` 可能有 1-2 秒延迟 → 可接受，上传队列本身有 2 秒延迟启动
- **[Risk] allowCellularOnce 在上传中途网络切换** — 用户确认蜂窝上传后，如果中途切到 Wi-Fi 再切回蜂窝，标志已重置 → 队列会暂停，用户需再次手动触发。这是合理行为，避免无限蜂窝上传
- **[Trade-off] 默认关闭** — 不影响现有用户，但新用户需要主动发现并开启。考虑到大部分用户可能不在意流量，默认关闭是合理的
