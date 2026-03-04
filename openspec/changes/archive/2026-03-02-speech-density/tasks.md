## 1. Vault — 密度计算核心

- [x] 1.1 新建 `vault/src/hemory_vault/timeline/density.py`：实现 `count_effective_chars(text)` 函数（CJK 逐字 + 非 CJK 按词 + 去标点）
- [x] 1.2 实现 `compute_speech_density(srt_content: str, bucket_minutes: int = 5)` 函数：解析 SRT 时间戳，按桶聚合字数，归一化密度
- [x] 1.3 实现 `load_or_compute_density(backend, user_id, date) -> dict` 函数：缓存判断（`srt_generated_at` vs `density_generated_at`），命中返回缓存，否则计算并写入 `.density.json` + 更新 timeline JSON
- [x] 1.4 为 `count_effective_chars` 和 `compute_speech_density` 编写单元测试（中英文混合、纯中文、纯英文、空文本、标点边界）

## 2. Vault — API 端点

- [x] 2.1 在 `vault/src/hemory_vault/timeline/api.py` 的 `create_timeline_router` 中新增 `GET /{date}/speech-density` 端点
- [x] 2.2 端点实现：认证（JWT 取 user_id / 共享密钥取 query param）、调用 `load_or_compute_density`、返回 JSON 响应
- [x] 2.3 处理异常：SRT 不存在返回 404、SRT 无有效内容返回 404
- [x] 2.4 编写 API 端点集成测试（正常计算、缓存命中、SRT 不存在、认证校验）

## 3. Vault — timeline JSON schema 扩展

- [x] 3.1 确认 `srt_generated_at` 字段已在 `get_day_srt` 中写入（上一个变更已完成）
- [x] 3.2 确认 `density_generated_at` 字段在密度计算后正确写入 timeline JSON

## 4. iOS App — 数据模型与服务

- [x] 4.1 在 `TimelineService.swift` 中新增 `fetchSpeechDensity(date:)` 方法，请求 `GET /timeline/{date}/speech-density`
- [x] 4.2 新建 `SpeechDensityBucket` 模型（`minute: Int, charCount: Int, density: Double`）和 `SpeechDensityResponse` 模型

## 5. iOS App — ViewModel 集成

- [x] 5.1 `TimelineViewModel` 新增 `@Published var speechDensityBuckets: [SpeechDensityBucket] = []`
- [x] 5.2 `TimelineViewModel` 新增 `@Published var showSpeechDensity: Bool`（持久化到 UserDefaults，key: `speechDensityOverlay.enabled`，默认 true）
- [x] 5.3 在 `loadTimeline()` 完成后异步调用 `fetchSpeechDensity`，失败静默处理
- [x] 5.4 日期切换时清除旧密度数据并重新加载

## 6. iOS App — 叠加视图

- [x] 6.1 新建 `SpeechDensityOverlayView.swift`：参数 `buckets`、`hourHeight`、`leadingOffset`，每个桶画 `RoundedRectangle`（orange, opacity 0.4）
- [x] 6.2 在 `HomeView.realTimelineView` 的 ZStack 中，步数叠加层之后、日程叠加层之前插入 `SpeechDensityOverlayView`
- [x] 6.3 受 `timelineViewModel.showSpeechDensity` toggle 控制显隐

## 7. iOS App — Toggle 控件

- [x] 7.1 `HealthLayerToggleView` 新增 `showSpeechDensity: Binding<Bool>?` 参数（icon: `text.bubble.fill`，label: "语密"，color: `.orange`）
- [x] 7.2 `HomeView` 中传入 `showSpeechDensity` binding，toggle 始终可见（不受 HealthKit 权限约束）

## 8. 验证

- [x] 8.1 运行 Vault 全部 timeline 测试，确认无回归
- [x] 8.2 运行新增的密度计算单元测试和 API 集成测试
- [x] 8.3 Xcode 构建 iOS App，确认编译通过
