## Context

Hemory iOS App 当前的时间线视图（TimelineView）以 24 小时时间轴展示录音会话时段，使用 TimelineViewModel + TimelineService 从 Vault 获取 segment 数据。视图采用 SwiftUI，架构遵循 Clean Architecture + MVVM。

用户希望在同一时间轴上叠加 Apple HealthKit 健康数据（心率、步数、睡眠），形成"录音 + 身体状态"的完整记忆画像。健康数据完全在设备本地读取，不涉及后端变更。

当前项目未集成 HealthKit，需要从零引入 framework、entitlement 和授权流程。

## Goals / Non-Goals

**Goals:**
- 在时间线 24h 时间轴上叠加心率曲线、步数柱状图、睡眠区间色块
- 提供图层开关，用户可独立控制每种健康数据的显示/隐藏
- 摘要栏增加当日健康指标（平均心率、总步数）
- HealthKit 授权管理：首次使用时请求权限，优雅处理拒绝场景
- 健康数据按日期缓存，避免重复查询

**Non-Goals:**
- 不写入 HealthKit（只读）
- 不做健康数据的云端同步或上传
- 不做健康趋势分析或多日对比图表
- 不集成 Watch 端的 HealthKit 读取
- 不支持 HealthKit 以外的健康数据源

## Decisions

### 1. HealthKit 数据类型选择

选择心率（HKQuantityType.heartRate）、步数（HKQuantityType.stepCount）、睡眠分析（HKCategoryType.sleepAnalysis）三种类型。

理由：这三种数据覆盖了"身体活跃度 + 休息状态"的核心维度，且 Apple Watch 用户普遍有这些数据。后续可扩展血氧、运动等类型，但 MVP 先聚焦这三种。

### 2. 数据服务设计 — Actor-based HealthKitService

新建 `HealthKitService` 作为 Swift Actor，放在 `Data/Services/` 目录，遵循项目现有的 Service 模式。

```
HealthKitService (actor)
├── requestAuthorization() async throws
├── queryHeartRate(start:end:) async throws -> [HeartRateSample]
├── queryStepCount(start:end:) async throws -> [StepCountSample]
├── querySleep(start:end:clampStart:clampEnd:) async throws -> [SleepSample]
└── isAvailable: Bool
```

睡眠查询范围为当天 00:00~23:59:59，使用 `options: []` 区间重叠匹配，结果 clamp 到当天范围。支持 5 种睡眠阶段：inBed、asleepUnspecified、asleepCore、asleepDeep、asleepREM（兼容旧版 .asleep 映射为 asleepUnspecified）。睡眠时长 = 所有实际睡眠阶段之和（排除 inBed 清醒时段）。日志输出本地时间和时区标识。

理由：Actor 保证线程安全，与项目现有并发模型一致（async/await）。单一 Service 封装所有 HealthKit 交互，便于 Mock 测试。

替代方案：为每种数据类型创建独立 Service — 过度拆分，三种查询逻辑相似，统一管理更简洁。

### 3. 视图叠加方式 — ZStack 图层叠加

主界面实际使用 HomeView.realTimelineView（非 TimelineView），在其 ZStack 中集成：

```
ZStack(alignment: .topLeading) {
    hourGrid                // 固定 24 小时（0~23，无 24:00 行）
    sleepOverlayBlocks      // 透明红色睡眠块（合并后的连续大块，0-7点无数据时小点占位）
    segmentBlocks           // 现有录音色块（跨天截断到 23:59:59）
    crossMidnightBlocks     // 前一天跨夜录音溢出块（从 00:00 开始）
    currentTimeIndicator
}
```

睡眠色块使用 hemoryRed，实际数据 opacity 0.15，占位块使用小点边框（dash: [2, 3]）+ 极淡背景 opacity 0.03。每种健康数据作为独立子视图（HeartRateOverlay、StepCountOverlay、SleepOverlay），通过 `@Binding` 控制显示/隐藏。TimelineView 作为备用视图同步更新。

理由：与现有 ZStack 布局一致，图层独立互不干扰，开关控制简单。

替代方案：将健康数据合并到 segment block 中 — 耦合度高，难以独立控制显示。

### 4. 数据加载时机 — 与时间线并行加载

在 TimelineViewModel 中，`loadTimeline()` 调用时同时触发健康数据加载（TaskGroup 并行）。健康数据加载失败不影响时间线正常显示。

理由：并行加载减少等待时间；健康数据作为"增强信息"，不应阻塞核心功能。

### 5. 缓存策略 — 内存缓存 + 日期 key

HealthKitService 内部维护 `[String: HealthDayData]` 字典（key 为 yyyy-MM-dd），切换日期时先查缓存。不做磁盘持久化，因为 HealthKit 查询本身很快（< 100ms），且数据可能随时更新。

替代方案：UserDefaults 或文件缓存 — 健康数据实时性要求高，磁盘缓存可能展示过期数据。

### 6. 图层开关持久化 — UserDefaults

用户的图层显示偏好（心率/步数/睡眠 开关状态）存储在 UserDefaults，key 为 `healthOverlay.heartRate` 等。

理由：非敏感数据，UserDefaults 足够；与项目中其他偏好设置一致。

### 7. 睡眠时长计算

totalSleepMinutes = asleepCore + asleepDeep + asleepREM + asleepUnspecified 的总时长，排除 inBed 中的清醒时段。bedTime 取第一个 inBed 样本的 startDate，wakeTime 取最后一个 inBed 样本的 endDate。无当日睡眠数据时查询昨日回退值，昨日也无则默认 420 分钟。

### 8. 时间线固定 24 小时 + 跨天截断

时间线显示 00:00~23:00 共 24 个小时行（无 24:00 行）。录音块和睡眠块的时长截断到当天 23:59:59，防止超出时间线范围。

### 9. 睡眠块合并 + 0-7点占位

HealthKit 返回的多个睡眠阶段片段在显示前合并为连续大块（相邻/重叠按时间排序合并，统一 asleepCore 渲染）。0-7 点范围内无实际睡眠数据时，插入小点占位块（dash: [2, 3]，opacity 0.03 背景），表示数据不存在。

### 10. 录音覆盖率 + 跨夜录音

摘要栏去掉说话人数量，替换为"已覆盖N%"。计算公式：coveragePercentage = 录音总时长(分钟) / max(24*60 - estimatedSleepMinutes, 1) * 100，上限 100%。

前一天跨夜录音（endDate 在当天 00:00 之后）从前一天缓存中提取，在当天时间线从 00:00 开始显示溢出部分，颜色与正常录音块一致。

## Risks / Trade-offs

- [HealthKit 授权被拒] → 优雅降级：隐藏健康叠加区域，在设置中提供"重新授权"入口引导用户到系统设置
- [用户无 Apple Watch / 无健康数据] → 检测数据为空时不显示叠加图层，不影响原有时间线体验
- [心率数据量大（全天可能数千个采样点）] → 按小时聚合为平均值 + 最大值，减少渲染压力
- [HealthKit API 在模拟器上受限] → 开发阶段使用 Mock 数据，真机测试验证
- [隐私审核] → App Store 审核需要明确说明 HealthKit 用途，Info.plist 描述要准确
