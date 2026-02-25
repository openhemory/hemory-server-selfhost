# spec.local.iosapp.ui_timeline

> iOS App 时间线视图：增加健康数据叠加集成

## Dependencies

- `spec.domain.sync.timeline-data-model`
- `spec.local.iosapp.inf_healthkit-reader`

## MODIFIED Requirements

### Requirement: 时间线摘要信息
iOS App 时间线视图 SHALL 在顶部展示当日摘要，包含录音统计和健康指标。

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

## ADDED Requirements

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
- **THEN** 如果有录音段，MUST 自动滚动到第一个录音段前 1 小时位置
- **THEN** 如果无录音段且为今天，MUST 自动滚动到当前时刻前 1 小时位置
