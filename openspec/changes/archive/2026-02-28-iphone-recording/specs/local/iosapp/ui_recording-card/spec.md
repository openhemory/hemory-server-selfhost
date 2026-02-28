## ADDED Requirements

### Requirement: 录音卡片全局置顶显示
录音卡片 SHALL 在 HomeView 的 VStack 中、顶部按钮下方展开显示，不随 ScrollView 滚动。

#### Scenario: 布局位置
- **WHEN** `iPhoneRecordingViewModel.isRecording = true` 或 `isPaused = true` 或 `showInterruptionWarning = true`
- **THEN** MUST 在 HomeView 的 VStack 中，headerView / GlobalStatusBar 之后、ScrollView 之前插入显示
- **THEN** 出现/消失 MUST 有 `.move(edge: .top).combined(with: .opacity)` 过渡动画
- **THEN** MUST NOT 放在 ScrollView 内部（不随内容滚动）
- **THEN** MUST NOT 使用 overlay 浮在内容上方
- **THEN** MUST 使用纯色背景 `Color.hemoryCard.opacity(0.95)` + 阴影（不使用 `.ultraThinMaterial`，避免实时模糊的 GPU 开销）

### Requirement: 录音卡片紧凑单行布局
录音卡片 SHALL 使用紧凑的单行布局，高度约 46pt。

#### Scenario: 单行布局结构
- **WHEN** 录音卡片显示
- **THEN** MUST 在一行内排列：脉冲指示灯 + 时间 | 波形 | 暂停/停止按钮
- **THEN** 左侧区域（指示灯+时间）MUST 固定最小宽度 70pt
- **THEN** 中间波形 MUST 占满剩余宽度
- **THEN** 右侧按钮区域 MUST 紧凑排列（30x30pt 按钮，间距 6pt）
- **THEN** 整体内边距 MUST 为水平 12pt、垂直 8pt

### Requirement: 录音卡片实时状态显示
HomeView 的录音卡片 SHALL 显示真实的录音状态信息，替代当前的 mock 数据。

#### Scenario: 录音中状态显示
- **WHEN** `iPhoneRecordingViewModel.isRecording = true`
- **THEN** MUST 显示红色录音指示灯（脉冲动画，0.8 秒周期）
- **THEN** MUST 显示实时录音时长（格式 `MM:SS` 或 `H:MM:SS`），数据来源为 `totalSessionElapsedSeconds`
- **THEN** 时长 MUST 使用等宽字体（`.monospaced`，13pt）
- **THEN** 时长 MUST 包含所有分段的累计时长（跨分段不重置）

#### Scenario: 专业波形可视化（Canvas 绘制）
- **WHEN** 录音进行中
- **THEN** MUST 使用 SwiftUI `Canvas` 绘制实时滚动波形
- **THEN** 波形高度 MUST 为 28pt
- **THEN** 波形 MUST 包含 60 根直角矩形柱子，自动铺满可用宽度（柱宽和间距由宽度动态计算）
- **THEN** 不使用圆角矩形（`roundedRect`），使用 `CGRect` 直接填充以减少路径计算开销
- **THEN** 新采样数据 MUST 追加到右侧，旧数据向左滚动（DAW 风格）
- **THEN** 音量 MUST 从 dB 归一化到 0~1 范围（`(dB + 60) / 60`）
- **THEN** 波形条 MUST 中心对称绘制（从中线向上下延伸）
- **THEN** 波形条颜色 MUST 随振幅从青蓝渐变到亮紫（hue 0.55~0.67），饱和度 0.8，亮度随振幅 0.5~1.0
- **THEN** 波形条透明度 MUST 随振幅变化（`0.3 + 0.7 * amplitude`）
- **THEN** 波形数据 MUST 通过独立的 `AudioMeter`（`CurrentValueSubject`）传递，不触发 ViewModel 的 `objectWillChange`
- **THEN** 波形视图 MUST 通过 Combine `.throttle(250ms)` 订阅 `AudioMeter.subject`，仅在有新采样时触发重绘（~4Hz）
- **THEN** MUST NOT 使用 `TimelineView` 或持续定时器驱动重绘

#### Scenario: 暂停状态显示
- **WHEN** `iPhoneRecordingViewModel.isPaused = true`
- **THEN** 录音指示灯 MUST 变为黄色且停止脉冲动画
- **THEN** 时长显示 MUST 冻结（不继续计时）
- **THEN** 波形 MUST 停止更新，已有波形条透明度降至 0.15

#### Scenario: 分段指示
- **WHEN** `currentSegmentIndex > 0`（已发生自动切分）
- **THEN** MUST 在时间旁显示分段编号（如 `·2`）

### Requirement: 录音卡片控制按钮
录音卡片 SHALL 提供暂停/恢复和停止控制。

#### Scenario: 暂停/恢复按钮
- **WHEN** 录音进行中（`isRecording = true && !isPaused`）
- **THEN** MUST 显示暂停按钮（`pause.fill` 图标，12pt，白色，30x30 圆形，白色 12% 透明背景）
- **WHEN** 录音已暂停（`isPaused = true`）
- **THEN** MUST 显示恢复按钮（`play.fill` 图标）
- **WHEN** 用户点击暂停/恢复按钮
- **THEN** MUST 调用 `iPhoneRecordingViewModel.pauseRecording()` 或 `resumeRecording()`

#### Scenario: 停止按钮
- **WHEN** 录音进行中或已暂停
- **THEN** MUST 显示停止按钮（`stop.fill` 图标，12pt，白色，30x30 圆形，hemoryRed 70% 透明背景）
- **WHEN** 用户点击停止按钮
- **THEN** MUST 调用 `iPhoneRecordingViewModel.stopRecording()`

### Requirement: 最短录音提示
录音卡片 SHALL 在录音时长不足时显示提示。

#### Scenario: 录音过短提示
- **WHEN** 用户停止录音且时长 < 10 秒
- **THEN** MUST 显示 alert 提示"录音时长不足 10 秒，已自动丢弃"
- **THEN** 录音文件 MUST 被丢弃

### Requirement: 中断警告覆盖层
录音卡片 SHALL 在音频中断时显示警告。

#### Scenario: 中断警告显示
- **WHEN** `iPhoneRecordingViewModel.showInterruptionWarning = true`
- **THEN** MUST 在录音卡片主行上方显示紧凑的中断警告行
- **THEN** MUST 显示警告图标 + 中断原因 + "恢复"/"停止"按钮，全部在一行内
- **THEN** 背景 MUST 为 `hemoryYellow` 8% 透明

### Requirement: 低电量警告显示
录音卡片 SHALL 在低电量时显示警告。

#### Scenario: 低电量提示
- **WHEN** `iPhoneRecordingViewModel.showLowBatteryWarning = true`
- **THEN** MUST 在主行上方显示紧凑的低电量提示（电池图标 + "电量低"，10pt 字体）
- **THEN** 警告 MUST 不增加显著高度
