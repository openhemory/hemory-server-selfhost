## MODIFIED Requirements

### Requirement: 每日时间线视图
iOS App SHALL 提供每日时间线视图，展示当天所有录音会话在 24 小时时间轴上的分布。

#### Scenario: 展示录音时间段
- **WHEN** 用户打开某日的时间线视图
- **THEN** MUST 立即从本地缓存渲染时间线（如有缓存），避免白屏等待
- **THEN** MUST 异步从服务端刷新最新数据，叠加更新到已渲染的时间线上
- **THEN** MUST 在 24 小时时间轴上显示每个 segment 的覆盖区间，严格按 `start_time` 到 `end_time` 对齐时间线
- **THEN** 色块的 Y 偏移 MUST 由 `startDate` 的时/分/秒精确计算（含秒级精度），高度 MUST 由 `endDate - startDate` 的时间跨度决定，MUST NOT 使用 `durationMs`
- **THEN** 跨午夜录音块（`CrossMidnightSegment`）MUST 从 00:00 开始，高度由 `endDate` 决定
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
- **WHEN** 某日没有任何录音（segments 为空）且未在录音中
- **THEN** MUST 显示空状态提示（如"今天还没有录音"）

#### Scenario: 麦克风按钮接入真实录音
- **WHEN** 用户点击 HomeView 右上角麦克风按钮且当前未录音
- **THEN** MUST 调用 `iPhoneRecordingViewModel.startRecording()`
- **WHEN** 当前录音中或已暂停
- **THEN** 麦克风按钮 MUST 变为纯状态指示（红色背景 + `PulseModifier` 脉冲动画），不可点击
- **THEN** 暂停时指示灯透明度 MUST 降至 0.6 且停止脉冲
- **THEN** MUST NOT 提供停止功能，避免误触（停止操作由录音卡片中的停止按钮承担）

#### Scenario: 录音卡片数据驱动
- **WHEN** `iPhoneRecordingViewModel.isRecording = true`
- **THEN** HomeView MUST 在 VStack 中 headerView 之后、ScrollView 之前插入 `RecordingCardView`
- **THEN** 录音卡片 MUST NOT 使用 overlay，而是作为 VStack 子视图从顶部按钮下方展开
- **THEN** 录音卡片 MUST 显示实时时长、Canvas 滚动波形、控制按钮（紧凑单行布局）
- **THEN** MUST 替代现有的 mock 录音卡片

#### Scenario: 录音中时间线实时更新
- **WHEN** iPhone 正在录音
- **THEN** 当天时间线 MUST 实时显示正在录音的时间段（以动态色块标识）
- **THEN** 色块 MUST 随录音时长增长而延伸
