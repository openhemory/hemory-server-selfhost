# spec.local.iosapp.inf_healthkit-reader

> HealthKit 数据读取服务 — 授权管理、按日期查询心率/步数/睡眠样本、内存缓存

## Dependencies

- `spec.arch.iosapp`

## ADDED Requirements

### Requirement: HealthKit 授权管理
iOS App SHALL 通过 HealthKitService 管理 HealthKit 读取授权。

#### Scenario: 首次请求授权
- **WHEN** 用户首次开启健康数据叠加功能
- **THEN** MUST 调用 HKHealthStore.requestAuthorization 请求读取心率、步数、睡眠分析三种数据类型
- **THEN** MUST NOT 请求写入权限

#### Scenario: 授权被拒绝
- **WHEN** 用户拒绝 HealthKit 授权
- **THEN** MUST 将授权状态标记为未授权
- **THEN** MUST NOT 显示任何健康数据叠加图层
- **THEN** MUST 在设置中提供"健康数据权限"入口，引导用户前往系统设置开启

#### Scenario: 授权状态查询
- **WHEN** App 启动或时间线视图加载时
- **THEN** MUST 检查当前授权状态，避免重复弹出授权弹窗
- **THEN** 如果已授权，MUST 直接加载健康数据

#### Scenario: 设备不支持 HealthKit
- **WHEN** 设备不支持 HealthKit（如 iPad）
- **THEN** MUST 通过 HKHealthStore.isHealthDataAvailable() 检测
- **THEN** MUST 隐藏所有健康数据相关 UI

### Requirement: 心率数据查询
iOS App SHALL 支持按日期查询心率采样数据。

#### Scenario: 查询指定日期心率
- **WHEN** 请求某日的心率数据
- **THEN** MUST 查询该日 00:00:00 至 23:59:59（本地时区）范围内的 HKQuantitySample（heartRate）
- **THEN** MUST 返回按时间排序的心率采样数组，每个采样包含时间戳和 BPM 值

#### Scenario: 心率数据聚合
- **WHEN** 某小时内心率采样超过 60 个
- **THEN** MUST 按小时聚合为平均值和最大值，减少渲染数据量
- **THEN** 聚合后每小时最多保留 1 个数据点（平均 BPM）

#### Scenario: 无心率数据
- **WHEN** 指定日期无心率采样
- **THEN** MUST 返回空数组
- **THEN** MUST NOT 抛出错误

### Requirement: 步数数据查询
iOS App SHALL 支持按日期查询步数统计数据。

#### Scenario: 查询指定日期步数
- **WHEN** 请求某日的步数数据
- **THEN** MUST 使用 HKStatisticsCollectionQuery 按小时区间统计步数
- **THEN** MUST 返回 24 个小时区间的步数数组（无数据的小时为 0）

#### Scenario: 查询当日总步数
- **WHEN** 请求某日的步数摘要
- **THEN** MUST 返回当日累计总步数

### Requirement: 睡眠数据查询
iOS App SHALL 支持按日期查询睡眠分析数据。

#### Scenario: 查询指定日期睡眠
- **WHEN** 请求某日的睡眠数据
- **THEN** MUST 查询当天 00:00:00 至 23:59:59（本地时区）范围，使用 `options: []` 区间重叠匹配，捕获所有与当天有交集的 HKCategorySample（sleepAnalysis）
- **THEN** 查询结果 MUST clamp 到当天 00:00~23:59:59 范围内
- **THEN** MUST 返回睡眠区间数组，每个区间包含开始时间、结束时间和睡眠阶段（inBed、asleepUnspecified、asleepCore、asleepDeep、asleepREM）
- **THEN** MUST 兼容旧版 HKCategoryValueSleepAnalysis.asleep，映射为 asleepUnspecified
- **THEN** MUST 在日志中输出本地时间（HH:mm）和时区标识，便于调试

#### Scenario: 睡眠区间跨天
- **WHEN** 睡眠区间跨越午夜
- **THEN** MUST 通过 `options: []` 区间重叠匹配捕获跨天睡眠样本
- **THEN** MUST 使用 clampStart/clampEnd 参数将结果裁剪到当日 00:00~23:59:59 范围内显示

### Requirement: 数据缓存
iOS App SHALL 对 HealthKit 查询结果进行内存缓存。

#### Scenario: 缓存命中
- **WHEN** 请求的日期数据已在缓存中
- **THEN** MUST 直接返回缓存数据，不重复查询 HealthKit

#### Scenario: 缓存失效
- **WHEN** 用户手动刷新时间线
- **THEN** MUST 清除对应日期的健康数据缓存并重新查询

#### Scenario: 缓存 key
- **WHEN** 存储缓存数据
- **THEN** MUST 使用日期字符串（yyyy-MM-dd）作为缓存 key

### Requirement: 睡眠回退值
iOS App SHALL 在无当日睡眠数据时提供回退值。

#### Scenario: 当日无睡眠数据
- **WHEN** 当日查询返回空睡眠数据
- **THEN** MUST 查询昨日 00:00~23:59:59 的睡眠数据，计算总时长作为回退值

#### Scenario: 昨日也无睡眠数据
- **WHEN** 昨日睡眠查询也返回空
- **THEN** MUST 使用默认值 420 分钟（7 小时）作为回退值

#### Scenario: 睡眠时长计算
- **WHEN** 计算 totalSleepMinutes
- **THEN** MUST 只统计实际睡眠阶段（asleepCore + asleepDeep + asleepREM + asleepUnspecified）的时长
- **THEN** MUST 排除 inBed 中的清醒时段
- **THEN** MUST 提供 bedTime（第一个 inBed 开始时间）和 wakeTime（当天中午 12:00 前结束的最后一个 inBed 样本的 endDate，即昨晚睡眠的早起时间；无符合条件的样本时返回 nil）
