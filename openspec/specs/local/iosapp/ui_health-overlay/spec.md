# spec.local.iosapp.ui_health-overlay

> 时间线健康数据叠加视图 — 心率曲线、步数柱状、睡眠色块、图层开关控制

## Dependencies

- `spec.local.iosapp.inf_healthkit-reader`
- `spec.local.iosapp.ui_timeline`

## ADDED Requirements

### Requirement: 心率曲线叠加
iOS App SHALL 在时间线 24h 时间轴上叠加心率曲线。

#### Scenario: 显示心率曲线
- **WHEN** 心率叠加开关开启且有心率数据
- **THEN** MUST 在时间轴右侧区域绘制心率折线图，X 轴对齐 24h 时间轴，Y 轴为 BPM
- **THEN** 曲线颜色 MUST 使用红色系（hemoryRed），透明度 0.6
- **THEN** 曲线 MUST 不遮挡录音 segment 色块（叠加在 segment 之上，半透明）

#### Scenario: 心率数值标注
- **WHEN** 心率曲线显示时
- **THEN** MUST 在曲线最高点和最低点标注 BPM 数值

#### Scenario: 无心率数据
- **WHEN** 心率叠加开关开启但无心率数据
- **THEN** MUST NOT 显示心率曲线
- **THEN** MUST NOT 显示任何占位或错误提示

### Requirement: 步数柱状图叠加
iOS App SHALL 在时间线 24h 时间轴上叠加每小时步数柱状图。

#### Scenario: 显示步数柱状图
- **WHEN** 步数叠加开关开启且有步数数据
- **THEN** MUST 在每个小时区间底部绘制水平柱状条，宽度按该小时步数占全天最大小时步数的比例
- **THEN** 柱状条颜色 MUST 使用绿色系（hemoryGreen），透明度 0.4
- **THEN** 柱状条高度 MUST 限制在小时格高度的 30% 以内

#### Scenario: 无步数数据
- **WHEN** 步数叠加开关开启但所有小时步数为 0
- **THEN** MUST NOT 显示任何柱状条

### Requirement: 睡眠区间色块叠加
iOS App SHALL 在时间线 24h 时间轴上叠加睡眠区间色块。

#### Scenario: 显示睡眠区间
- **WHEN** 睡眠叠加开关开启且有睡眠数据
- **THEN** MUST 将相邻/重叠的睡眠片段合并为连续大块后显示
- **THEN** 合并后的色块 MUST 使用透明红色（hemoryRed），统一 opacity 0.15
- **THEN** 色块覆盖整个时间轴宽度
- **THEN** 色块跨天时 MUST 截断到当天 23:59:59

#### Scenario: 0-7点无睡眠数据占位
- **WHEN** 0:00~7:00 范围内无实际睡眠数据
- **THEN** MUST 显示小点占位块（dash: [2, 3]，边框 hemoryRed opacity 0.2，背景 opacity 0.03）
- **THEN** 占位块范围固定为 00:00~07:00
- **THEN** 如果有实际睡眠数据覆盖 0-7 点范围，MUST NOT 显示占位块

#### Scenario: 睡眠色块与录音色块共存
- **WHEN** 睡眠区间与录音 segment 时间重叠
- **THEN** 睡眠色块 MUST 绘制在录音色块之下（z-order 更低）

### Requirement: 图层开关控制
iOS App SHALL 提供健康数据图层的显示/隐藏控制。

#### Scenario: 图层开关 UI
- **WHEN** 时间线视图加载且 HealthKit 已授权
- **THEN** MUST 在摘要栏下方显示图层开关区域
- **THEN** MUST 提供三个独立开关：心率、步数、睡眠
- **THEN** 每个开关 MUST 显示对应图标和标签

#### Scenario: 开关状态持久化
- **WHEN** 用户切换某个图层开关
- **THEN** MUST 立即更新时间轴显示
- **THEN** MUST 将开关状态持久化到 UserDefaults
- **THEN** 下次打开时间线时 MUST 恢复上次的开关状态

#### Scenario: 默认开关状态
- **WHEN** 用户首次使用健康数据叠加功能
- **THEN** 所有图层开关 MUST 默认为开启状态

#### Scenario: HealthKit 未授权时隐藏开关
- **WHEN** HealthKit 未授权或设备不支持
- **THEN** MUST 隐藏图层开关区域
- **THEN** MUST NOT 显示任何健康数据相关 UI

### Requirement: 健康数据摘要
iOS App SHALL 在时间线摘要栏展示当日健康指标。

#### Scenario: 显示健康摘要
- **WHEN** 时间线视图加载完成
- **THEN** MUST 在摘要栏显示"已覆盖N%"（覆盖率 = 录音总时长 / (24h - estimatedSleepMinutes)），替代原有的说话人数量
- **THEN** 如果 HealthKit 已授权且有数据，MUST 额外显示：平均心率（BPM）、总步数
- **THEN** 心率图标 MUST 使用 heart.fill，步数图标 MUST 使用 figure.walk

#### Scenario: 部分数据缺失
- **WHEN** 仅有心率数据但无步数数据（或反之）
- **THEN** MUST 只显示有数据的指标，隐藏无数据的指标

#### Scenario: 无任何健康数据
- **WHEN** HealthKit 已授权但当日无任何健康数据
- **THEN** MUST NOT 在摘要栏显示健康指标

#### Scenario: 无任何健康数据时的覆盖率
- **WHEN** HealthKit 未授权或无数据
- **THEN** MUST 仍然显示覆盖率，使用默认 estimatedSleepMinutes（420 分钟）计算
