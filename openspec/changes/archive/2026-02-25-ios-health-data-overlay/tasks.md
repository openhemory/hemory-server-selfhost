## 1. 项目配置

- [x] 1.1 在 Xcode 项目中添加 HealthKit framework 和 HealthKit entitlement
- [x] 1.2 在 Info.plist 中添加 `NSHealthShareUsageDescription` 隐私描述
- [x] 1.3 定义健康数据实体：HeartRateSample、StepCountSample、SleepSample、HealthDayData（放在 Domain/Entities/）

## 2. HealthKit 数据服务

- [x] 2.1 创建 `HealthKitService` actor（Data/Services/HealthKitService.swift）：HKHealthStore 初始化、isHealthDataAvailable 检测
- [x] 2.2 实现 requestAuthorization() — 请求心率、步数、睡眠分析的只读权限
- [x] 2.3 实现 queryHeartRate(date:) — 按日期查询心率采样，超过 60 个/小时时按小时聚合
- [x] 2.4 实现 queryStepCount(date:) — 使用 HKStatisticsCollectionQuery 按小时统计步数
- [x] 2.5 实现 querySleep(date:) — 查询睡眠分析样本，处理跨天区间裁剪
- [x] 2.6 实现内存缓存：按 yyyy-MM-dd key 缓存 HealthDayData，支持手动刷新清除

## 3. 叠加视图组件

- [x] 3.1 创建 HeartRateOverlayView — 在 24h 时间轴上绘制心率折线图（Path），标注最高/最低 BPM
- [x] 3.2 创建 StepCountOverlayView — 在每小时区间绘制水平柱状条，宽度按比例，高度限制 30%
- [x] 3.3 创建 SleepOverlayView — 透明红色（hemoryRed）睡眠背景块，支持实心/小点占位两种样式
- [x] 3.4 创建 HealthLayerToggleView — 三个独立开关（心率/步数/睡眠），带图标和标签

## 4. 时间线集成

- [x] 4.1 扩展 TimelineViewModel：添加健康数据属性（heartRates、stepCounts、sleepSamples、图层开关状态）
- [x] 4.2 在 loadTimeline() 中使用 TaskGroup 并行加载健康数据，失败静默降级
- [x] 4.3 在 TimelineView 的 ZStack 中集成健康叠加图层（睡眠在 segment 之下，心率/步数在 segment 之上）
- [x] 4.4 在 summaryBar 中增加平均心率和总步数指标（HealthKit 已授权且有数据时显示）
- [x] 4.5 在 summaryBar 下方集成 HealthLayerToggleView（HealthKit 未授权时隐藏）

## 5. 图层开关持久化

- [x] 5.1 实现 UserDefaults 读写图层开关状态（healthOverlay.heartRate / stepCount / sleep）
- [x] 5.2 首次使用时默认所有开关为开启状态

## 6. 授权与降级

- [x] 6.1 在设置页（SettingsView）添加"健康数据权限"入口，未授权时引导用户前往系统设置
- [x] 6.2 设备不支持 HealthKit 时隐藏所有健康数据相关 UI

## 7. 验证

- [ ] 7.1 真机测试：HealthKit 授权流程、数据查询、叠加显示
- [ ] 7.2 降级测试：拒绝授权、无数据、无 Apple Watch 场景
- [x] 7.3 Xcode build 验证无编译错误和警告

## 8. 后续优化（已完成）

- [x] 8.1 HomeView dateSummaryBar: 说话人替换为已覆盖N%
- [x] 8.2 HomeView realTimelineView: 集成睡眠透明红色背景块
- [x] 8.3 时间线固定显示 00:00~23:00（无 24:00 行）
- [x] 8.4 睡眠查询改为当天 00:00~23:59:59 + options: [] 区间重叠匹配
- [x] 8.5 SleepStage 新增 asleepUnspecified，兼容旧版 .asleep
- [x] 8.6 睡眠颜色从紫色改为透明红色（hemoryRed）
- [x] 8.7 睡眠片段合并为连续大块显示
- [x] 8.8 睡眠时长 = Core+Deep+REM+Unspecified（排除 inBed 清醒时段）
- [x] 8.9 新增 bedTime/wakeTime 计算属性 + 时区日志
- [x] 8.10 0-7 点无睡眠数据时显示小点占位块
- [x] 8.11 录音块/睡眠块跨天截断到 23:59:59
- [x] 8.12 前一天跨夜录音从 00:00 开始显示溢出块
