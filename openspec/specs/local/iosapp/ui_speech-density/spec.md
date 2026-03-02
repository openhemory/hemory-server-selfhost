# spec.local.iosapp.ui_speech-density

> iOS App 说话密度叠加层 — 手动触发计算、热力图渲染、toggle 控制

## Dependencies

- `spec.local.vault.app_speech-density`
- `spec.local.iosapp.ui_timeline`

## ADDED Requirements

### Requirement: 说话密度叠加视图
iOS App SHALL 在时间线视图上以热力图方式叠加说话密度。

#### Scenario: 渲染密度热力图
- **WHEN** 说话密度数据已加载且 toggle 开启
- **THEN** MUST 在 24h 时间轴上为每个非零桶绘制全宽色块
- **THEN** 色块 Y 偏移 MUST 由 `bucket.minute / 60.0 * hourHeight` 计算
- **THEN** 色块高度 MUST 为 `5.0 / 60.0 * hourHeight`（固定 5 分钟窗口）
- **THEN** 色块宽度 MUST 与录音 segment 色块一致（`.padding(.leading, 60)` + `.padding(.trailing, HemorySpacing.md)`）
- **THEN** 色块颜色 MUST 为 `Color.orange`，opacity 由 density 线性映射（0.08~0.50）
- **THEN** 叠加层的 `.frame(height:)` MUST 使用 `alignment: .topLeading`，确保色块坐标系与时间轴 00:00 顶部对齐
- **THEN** 叠加层 MUST 设置 `.allowsHitTesting(false)`

#### Scenario: 无密度数据
- **WHEN** 密度 API 返回 404 或加载失败
- **THEN** MUST 隐藏说话密度叠加层
- **THEN** MUST NOT 影响其他叠加层和主时间线的正常展示

### Requirement: 说话密度手动触发
iOS App SHALL 在 dateSummaryBar 中提供"语密"按钮，手动触发密度计算。

#### Scenario: 语密按钮
- **WHEN** 用户点击 dateSummaryBar 中的"语密"按钮
- **THEN** MUST 调用 `GET /timeline/{date}/speech-density` 请求密度数据
- **THEN** 请求中 MUST 显示 ProgressView 并禁用按钮
- **WHEN** 请求成功返回数据
- **THEN** MUST 将密度数据加载到叠加层并自动开启 showSpeechDensity toggle
- **WHEN** 请求返回空数据或失败
- **THEN** MUST 弹出 alert 提示"当天无 SRT 数据，请先确认已有录音并完成转写"

### Requirement: 说话密度 toggle 控制
iOS App SHALL 提供独立的说话密度显隐开关。

#### Scenario: Toggle 按钮
- **WHEN** 时间线视图显示时
- **THEN** HealthLayerToggleView MUST 包含说话密度 toggle 按钮
- **THEN** toggle icon MUST 为 `text.bubble.fill`，label MUST 为"语密"，color MUST 为 `.orange`
- **THEN** toggle 状态 MUST 持久化到 UserDefaults（key: `speechDensityOverlay.enabled`，默认 true）

#### Scenario: Toggle 独立性
- **WHEN** 用户切换说话密度 toggle
- **THEN** MUST NOT 影响其他叠加层（心率、步数、睡眠、日程、录音）的显隐状态
- **THEN** toggle MUST 独立于 HealthKit 权限判断，始终可见

### Requirement: 密度数据自动加载
iOS App SHALL 在时间线加载完成后异步拉取说话密度数据。

#### Scenario: 自动加载
- **WHEN** `TimelineViewModel.loadTimeline()` 完成
- **THEN** MUST 异步请求 `GET /timeline/{date}/speech-density`
- **THEN** 请求 MUST 携带 JWT Bearer token
- **THEN** 失败 MUST 静默处理，不弹出错误提示

#### Scenario: 日期切换时重新加载
- **WHEN** 用户切换查看日期
- **THEN** MUST 清除旧密度数据并重新请求新日期的密度数据
