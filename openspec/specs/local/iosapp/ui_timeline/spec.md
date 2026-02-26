# spec.local.iosapp.ui_timeline

> iOS App 时间线视图：每日时间轴展示录音覆盖时段、说话人、conversation 边界、健康数据叠加

## Dependencies

- `spec.domain.sync.timeline-data-model`
- `spec.local.iosapp.inf_healthkit-reader`

## ADDED Requirements

### Requirement: 每日时间线视图
iOS App SHALL 提供每日时间线视图，展示当天所有录音会话在 24 小时时间轴上的分布。

#### Scenario: 展示录音时间段
- **WHEN** 用户打开某日的时间线视图
- **THEN** MUST 立即从本地缓存渲染时间线（如有缓存），避免白屏等待
- **THEN** MUST 异步从服务端刷新最新数据，叠加更新到已渲染的时间线上
- **THEN** MUST 在 24 小时时间轴上显示每个 segment 的覆盖区间（start_time 到 end_time）
- **THEN** 有录音的时间段 MUST 以高亮色块标识，无录音的时间段为空白

#### Scenario: 展示 segment 状态
- **WHEN** segment 的 status 为 `uploaded`
- **THEN** MUST 以浅色或半透明样式显示，标注"处理中"
- **WHEN** segment 的 status 为 `processed`
- **THEN** MUST 以正常样式显示
- **WHEN** segment 的 status 为 `failed`
- **THEN** MUST 以警告样式显示，标注"处理失败"

#### Scenario: 展示说话人信息
- **WHEN** segment 的 status 为 `processed` 且 speakers 不为空
- **THEN** MUST 在 segment 区间内显示说话人名称（或 spk_NN 标签）
- **THEN** 不同说话人 MUST 使用不同颜色区分

#### Scenario: 无录音的日期
- **WHEN** 某日没有任何录音（segments 为空）
- **THEN** MUST 显示空状态提示（如"今天还没有录音"）

### Requirement: 日期导航
iOS App 时间线视图 SHALL 支持日期切换。

#### Scenario: 左右滑动切换日期
- **WHEN** 用户在时间线视图左右滑动
- **THEN** MUST 切换到前一天或后一天的时间线

#### Scenario: 日期选择器
- **WHEN** 用户点击日期标题
- **THEN** MUST 弹出日期选择器，允许跳转到任意日期

#### Scenario: 有录音日期标记
- **WHEN** 日期选择器展示日历
- **THEN** 有录音的日期 MUST 以圆点或高亮标记（基于 range API 的 segment_count > 0）

#### Scenario: 默认显示今天
- **WHEN** 用户首次打开时间线视图
- **THEN** MUST 默认显示今天的时间线

### Requirement: Segment 交互
iOS App 时间线视图 SHALL 支持点击 segment 查看详情。

#### Scenario: 点击已处理的 segment
- **WHEN** 用户点击 status=processed 的 segment
- **THEN** MUST 导航到对应的 conversation 详情页（通过 conv_id）

#### Scenario: 点击未处理的 segment
- **WHEN** 用户点击 status=uploaded 的 segment
- **THEN** MUST 显示提示"录音正在处理中，请稍后查看"

#### Scenario: 点击失败的 segment
- **WHEN** 用户点击 status=failed 的 segment
- **THEN** MUST 显示错误信息和"重试"按钮

### Requirement: 时间线摘要信息
iOS App 时间线视图 SHALL 在顶部展示当日摘要。

#### Scenario: 展示当日摘要
- **WHEN** 时间线视图加载完成
- **THEN** MUST 在顶部显示：录音会话数、总录音时长、已覆盖N%（录音覆盖率）
- **THEN** 如果 HealthKit 已授权且有数据，MUST 额外显示：平均心率（BPM）、总步数

#### Scenario: 摘要数据来源
- **WHEN** 计算当日摘要
- **THEN** 录音会话数 MUST 等于 segments 数组长度
- **THEN** 总录音时长 MUST 为所有 segment 的 duration_ms 之和
- **THEN** 覆盖率 MUST 为 totalDurationMs / ((24*60 - estimatedSleepMinutes) * 60000) * 100，上限 100%
- **THEN** 平均心率 MUST 为当日所有心率采样的算术平均值
- **THEN** 总步数 MUST 为当日 HealthKit 步数累计值

### Requirement: 健康数据并行加载
iOS App 时间线视图 SHALL 在加载时间线数据时并行加载健康数据。

#### Scenario: 并行加载
- **WHEN** 用户打开或切换日期触发时间线加载
- **THEN** MUST 同时发起时间线数据和健康数据的加载请求（TaskGroup 并行）
- **THEN** 健康数据加载失败 MUST NOT 影响时间线正常显示

#### Scenario: 健康数据加载失败降级
- **WHEN** HealthKit 查询失败或超时
- **THEN** MUST 静默忽略错误，不显示健康叠加图层
- **THEN** MUST NOT 显示错误提示给用户

### Requirement: 时间线固定 24 小时显示
iOS App 时间线视图 SHALL 始终显示完整 24 小时，并正确处理跨天数据。

#### Scenario: 固定时间范围
- **WHEN** 时间线视图加载
- **THEN** MUST 显示 00:00 至 23:00 共 24 个小时行（无 24:00 行）
- **THEN** MUST NOT 根据录音段动态裁剪时间范围

#### Scenario: 录音块跨天截断
- **WHEN** 录音块时长超过当天 23:59:59
- **THEN** MUST 截断到当天 23:59:59，不超出时间线范围

#### Scenario: 前一天跨夜录音
- **WHEN** 前一天有录音延伸到当天（endDate 在当天 00:00 之后）
- **THEN** MUST 从前一天缓存中提取跨夜录音
- **THEN** MUST 在当天时间线从 00:00 开始显示溢出部分
- **THEN** 颜色与正常录音块一致

#### Scenario: 初始滚动位置
- **WHEN** 时间线视图首次显示
- **THEN** MUST 等待所有数据加载完成（时间线 + 健康数据 + 日历事件）后再执行滚动
- **THEN** MUST 自动滚动到起床时间对应的小时行（`wakeUpHour`）
- **THEN** 起床时间 MUST 优先取 HealthKit 睡眠数据中当天中午 12:00 前结束的最后一个 inBed 样本的 endDate 对应小时（即昨晚睡眠的早起时间，排除今晚入睡段）
- **THEN** 如果无睡眠数据，MUST 使用默认起床时间（UserDefaults `timeline.defaultWakeHour`，未设置时默认 7 点）
- **THEN** 默认起床时间 MUST 使用 `object(forKey:)` nil 检查，支持用户设置为 0 点
- **THEN** 默认起床时间 MUST 支持在设置页面自定义（0-23 小时）
- **THEN** 切换日期后 MUST 重新加载数据并重新滚动到起床时间位置

### Requirement: 时间线图层叠加顺序
iOS App 时间线视图 SHALL 按固定顺序叠加各图层（ZStack 从底到顶）。

#### Scenario: 图层顺序
- **WHEN** 时间线视图渲染
- **THEN** 第 1 层（最底）MUST 为 Hour Grid（24 小时网格行）
- **THEN** 第 2 层 MUST 为 Sleep Overlay（睡眠块，红色透明）
- **THEN** 第 3 层 MUST 为 Segment Color Blocks（录音段色块）
- **THEN** 第 4 层 MUST 为 Cross-Midnight Blocks（前一天跨夜录音块）
- **THEN** 第 5 层 MUST 为 Calendar Overlay（日历事件叠加）
- **THEN** 第 6 层（最顶）MUST 为 Current Time Indicator（当前时间指针，仅当天显示）

### Requirement: 睡眠占位块始终显示
iOS App 时间线视图 SHALL 在无睡眠数据时也显示占位睡眠块。

#### Scenario: 无健康数据或未来日期
- **WHEN** 当天无 HealthKit 睡眠数据（包括未来日期）
- **THEN** MUST 在 0:00 到默认起床时间之间显示虚线占位睡眠块（`isFallback = true`）
- **THEN** 占位块 MUST 始终显示，不受 `showSleep` 开关控制
- **THEN** 实际睡眠数据块 MUST 受 `showSleep` 开关控制
