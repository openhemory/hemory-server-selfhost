## Why

Hemory 的时间线视图目前只展示录音会话时段，缺少用户当天的身体状态上下文。将 Apple HealthKit 数据（心率、步数、睡眠等）叠加到 24 小时时间轴上，可以让用户在回顾对话时看到当时的身体状态，形成更完整的"记忆画像"。例如：会议期间心率偏高、午休时段有睡眠记录等。

## What Changes

- 新增 HealthKit 数据读取服务，请求授权并查询指定日期的健康样本（心率、步数、睡眠分析）
- 睡眠查询覆盖当天 00:00~23:59:59，使用区间重叠匹配（options: []），捕获所有与当天有交集的睡眠样本，结果 clamp 到当天范围
- 在时间线视图的 24 小时时间轴上叠加健康数据图层：心率曲线、步数柱状图、睡眠透明红色背景块（相邻睡眠阶段合并为连续大块）
- 0-7 点无睡眠数据时显示小点占位块，表示数据不存在
- 新增健康数据叠加开关，用户可在时间线视图中选择显示/隐藏各类健康数据
- 摘要栏去掉说话人，替换为"已覆盖N%"（录音覆盖率 = 录音时长 / (24h - 睡眠时间)）；保留平均心率、总步数
- 时间线固定显示完整 24 小时（00:00~23:00），录音块和睡眠块跨天时截断到 23:59:59
- 前一天跨夜录音在当天显示为从 00:00 开始的溢出块
- 需要在 Xcode 项目中添加 HealthKit capability 和 Info.plist 隐私描述

## Capabilities

### New Capabilities
- `inf_healthkit-reader`: HealthKit 数据读取服务 — 授权管理、按日期查询心率/步数/睡眠样本、数据缓存
- `ui_health-overlay`: 时间线健康数据叠加视图 — 心率曲线、步数柱状、睡眠色块、图层开关控制

### Modified Capabilities
- `ui_timeline`: 时间线视图需要集成健康数据叠加图层，摘要栏增加健康指标

## Impact

- Xcode 项目：需添加 HealthKit framework 和 entitlement
- Info.plist：需添加 `NSHealthShareUsageDescription` 隐私描述
- HomeView.swift：主界面集成健康数据叠加图层、摘要栏变更、固定 24h 时间线、跨天截断、跨夜录音块
- TimelineView.swift：备用时间线视图同步更新
- TimelineViewModel.swift：加载健康数据、覆盖率计算、睡眠合并逻辑、0-7点占位块、跨夜录音段
- 新增文件：HealthKitService.swift、HealthData.swift、HeartRateOverlayView.swift、StepCountOverlayView.swift、SleepOverlayView.swift、HealthLayerToggleView.swift
- 无后端变更，健康数据完全在设备本地读取
