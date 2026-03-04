## Why

当前时间线视图仅展示录音时间段的覆盖区间和说话人信息，但用户无法直观感知哪些时段"说话活跃"、哪些时段"安静"。通过在时间轴上叠加说话密度层（类似心率/步数叠加），用户可以快速定位高密度对话时段，辅助回忆和检索。

前提是已通过 `GET /timeline/{date}/srt` 生成并持久化了全日 SRT 文件。说话密度基于 SRT 中每个时间段的字数统计，按 5 分钟粒度聚合为密度数据。

## What Changes

### Vault 侧

- **新增 API** `GET /timeline/{date}/speech-density`：从已持久化的全日 SRT（`timeline/{YYYY}/{MMDD}.srt`）解析并计算说话密度
- **密度计算**：以 5 分钟为一个桶（bucket），统计该时间窗口内 SRT 条目的有效字符数（CJK 字符逐字计数 + 英文按单词计数，去除标点和空白）
- **归一化**：每个桶的密度 = `char_count / max_char_count`（全日最大桶值），范围 `0.0~1.0`
- **持久化**：计算结果保存到 `{user_id}/timeline/{YYYY}/{MMDD}.density.json`，timeline JSON 新增 `density_generated_at` 字段
- **缓存策略**：若 `density_generated_at >= srt_generated_at` 且 `.density.json` 存在，直接返回缓存；否则重新计算

### iOS App 侧

- **新增叠加层** `SpeechDensityOverlayView`：在 24h 时间轴上按 5 分钟桶绘制水平柱状条，模式与 `StepCountOverlayView` 一致
- **HealthLayerToggleView** 新增 toggle：`showSpeechDensity`
- **TimelineViewModel** 新增数据加载：请求 `/timeline/{date}/speech-density`

## Capabilities

### New Capabilities
- `spec.local.vault.app_speech-density`: Vault 说话密度计算与查询 API — 解析全日 SRT、5 分钟桶聚合、字数统计、密度归一化、结果持久化与缓存
- `spec.local.iosapp.ui_speech-density`: iOS App 说话密度叠加层 — 密度数据拉取、柱状条渲染、toggle 控制

### Modified Capabilities
- `spec.local.vault.app_timeline-query`: 新增 `density_generated_at` 字段到 timeline JSON schema
- `spec.local.iosapp.ui_timeline`: 新增说话密度叠加层到时间线视图的 ZStack 层级中

## Impact

**新增代码**（Vault）:
- `vault/src/hemory_vault/timeline/api.py`: 新增 `GET /{date}/speech-density` 端点
- `vault/src/hemory_vault/timeline/density.py`: 密度计算核心逻辑（SRT 解析、桶聚合、字数统计）

**新增代码**（iOS App）:
- `app/Hemory/Presentation/Views/SpeechDensityOverlayView.swift`: 叠加视图
- `app/Hemory/Data/Services/TimelineService.swift`: 新增密度 API 调用

**修改代码**:
- `app/Hemory/Presentation/Views/HomeView.swift`: ZStack 中添加密度叠加层
- `app/Hemory/Presentation/ViewModels/TimelineViewModel.swift`: 新增密度数据状态和加载逻辑
- `app/Hemory/Presentation/Views/HealthLayerToggleView.swift`: 新增 toggle

**新增文件**:
- `{user_id}/timeline/{YYYY}/{MMDD}.density.json`: 密度数据持久化文件

**API**:
- `GET /timeline/{date}/speech-density` — 新增，JWT/共享密钥认证
