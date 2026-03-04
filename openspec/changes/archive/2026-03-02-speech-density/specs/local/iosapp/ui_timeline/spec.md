# spec.local.iosapp.ui_timeline

> 每日时间线视图 — 新增说话密度热力图叠加层、录音块显隐控制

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
- **THEN** 录音色块的显隐 MUST 受 `showSegments` toggle 控制

#### Scenario: 叠加层 ZStack 层级
- **WHEN** 时间线视图渲染时
- **THEN** ZStack 层级从底到顶 MUST 为：小时网格 → 睡眠区间 → 录音色块 → 心率曲线 → 步数柱状 → **说话密度热力图** → 日程事件 → 触摸交互层 → 当前时间指示器
- **THEN** 说话密度叠加层 MUST 通过 `SpeechDensityOverlayView` 渲染
- **THEN** 说话密度叠加层 MUST 受 `showSpeechDensity` toggle 控制

#### Scenario: 录音块显隐控制
- **WHEN** 用户通过 HealthLayerToggleView 中的"录音"toggle 切换
- **THEN** MUST 控制 segment 色块和跨夜录音块的显隐
- **THEN** toggle icon MUST 为 `waveform`，label MUST 为"录音"，color MUST 为 `.hemoryYellow`
- **THEN** toggle 状态 MUST 持久化到 UserDefaults（key: `segmentsOverlay.enabled`，默认 true）
- **THEN** toggle MUST 排列在 HealthLayerToggleView 最左侧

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

#### Scenario: 全天 SRT 导出按钮
- **WHEN** 用户在 HomeView 的 dateSummaryBar 中点击"全天SRT"按钮
- **THEN** MUST 调用 Vault API `GET /timeline/{date}/srt`（date 为当前查看日期的 YYYY-MM-DD 格式）
- **THEN** 请求 MUST 携带 JWT Bearer token（通过 `AuthManager.shared.ensureValidToken()` 获取）
- **THEN** 下载中 MUST 显示 ProgressView 指示器，按钮 MUST 禁用避免重复点击
- **WHEN** 下载成功（HTTP 200）
- **THEN** MUST 将 SRT 内容保存为临时文件 `{date}.srt`
- **THEN** MUST 弹出系统分享面板（`UIActivityViewController`）允许用户分享到其他应用
- **WHEN** 下载失败
- **THEN** MUST 显示 alert 提示错误信息
- **WHEN** 收到 HTTP 401
- **THEN** MUST 调用 `AuthManager.shared.handleUnauthorized()` 处理 token 过期

#### Scenario: 语密计算按钮
- **WHEN** 用户在 dateSummaryBar 中点击"语密"按钮
- **THEN** MUST 请求 `GET /timeline/{date}/speech-density`
- **THEN** 请求中 MUST 显示 ProgressView 并禁用按钮
- **WHEN** 成功返回
- **THEN** MUST 加载密度数据到叠加层并开启 showSpeechDensity
- **WHEN** 无 SRT 数据
- **THEN** MUST 弹出 alert 提示错误
