# spec.local.iosapp.ui_timeline

> iOS App 时间线视图：每日时间轴展示录音覆盖时段、说话人、conversation 边界

## Dependencies

- `spec.domain.sync.timeline-data-model`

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
- **THEN** MUST 在顶部显示：录音会话数、总录音时长、说话人数量

#### Scenario: 摘要数据来源
- **WHEN** 计算当日摘要
- **THEN** 录音会话数 MUST 等于 segments 数组长度
- **THEN** 总录音时长 MUST 为所有 segment 的 duration_ms 之和
- **THEN** 说话人数量 MUST 为所有 processed segment 的 speakers 去重后的数量
