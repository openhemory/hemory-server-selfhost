# 电池容量指示器

> spec.local.watchapp.ui_battery-indicator

## Purpose

定义主界面顶部电池指示器的显示规范，使用 4 个 5x5 方块显示电量状态，帮助用户快速了解电池剩余电量。

## ADDED Requirements

### Requirement: 电池指示器显示电量状态
系统 MUST 在主界面顶部中间位置显示电池指示器，使用 4 个 5x5 方块根据电量百分比显示不同数量。

#### Scenario: 电量充足时显示 4 个绿色方块
- **WHEN** 系统检测到电量大于 75%
- **THEN** 显示 4 个绿色方块（5x5 像素，圆角 1pt）
- **AND** 方块间距为 3pt

#### Scenario: 电量较高时显示 3 个绿色方块
- **WHEN** 系统检测到电量在 50-75% 之间
- **THEN** 显示 3 个绿色方块
- **AND** 第 4 个方块以 20% 透明度显示

#### Scenario: 电量中等时显示 2 个黄色方块
- **WHEN** 系统检测到电量在 25-50% 之间
- **THEN** 显示 2 个黄色方块
- **AND** 其余 2 个方块以 20% 透明度显示

#### Scenario: 电量不足时显示 1 个红色方块
- **WHEN** 系统检测到电量在 10-25% 之间
- **THEN** 显示 1 个红色方块
- **AND** 其余 3 个方块以 20% 透明度显示

#### Scenario: 电量极低时显示 0 个方块
- **WHEN** 系统检测到电量低于 10%
- **THEN** 4 个方块全部以 20% 透明度显示（红色）
- **AND** 提供明显的低电量警告

### Requirement: 动态获取电池电量
系统 MUST 使用 WKInterfaceDevice API 获取实时电池电量并定期更新。

#### Scenario: 初始化时获取电量
- **WHEN** 系统初始化电池指示器组件
- **THEN** 调用 WKInterfaceDevice.current().batteryLevel 获取当前电量百分比
- **AND** 启用电池监控（isBatteryMonitoringEnabled = true）

#### Scenario: 每分钟自动更新电量
- **WHEN** 电池指示器显示在屏幕上
- **THEN** 使用 Timer.publish 每 60 秒更新一次电量数据
- **AND** 在主线程执行更新以保证 UI 响应

### Requirement: 指示器位置与上传指示器对称
电池指示器 MUST 位于顶部居中，与底部上传指示器对称布局。

#### Scenario: 顶部居中显示
- **WHEN** 系统渲染电池指示器
- **THEN** 指示器水平居中对齐
- **AND** 垂直位置距离顶部 22pt（与底部上传指示器的 8pt 形成视觉平衡）

### Requirement: 指示器仅在主界面显示
电池指示器 MUST 仅在 BreathingAuraView（主界面）显示，切换到其他页面时自动隐藏。

#### Scenario: 切换到录音列表时隐藏
- **WHEN** 用户上滑从主界面切换到录音列表
- **THEN** 指示器随 BreathingAuraView 一起消失
- **AND** 返回主界面时指示器重新显示
