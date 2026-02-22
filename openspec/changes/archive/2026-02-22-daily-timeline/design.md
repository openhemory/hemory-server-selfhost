## Context

当前 Hemory 系统的数据流为：Watch App 录音 → Vault 存储音频 → Worker 转写/声纹分析 → Vault 存储 conversation。用户在 iOS App 上只能看到 conversation 列表，缺少时间维度的全局视图。

现有存储结构：
- 音频：`{user_id}/audio/{YYYY}/{MMDD}/{baseName}.aac` + `{baseName}.json`（元数据）
- 会话：`{user_id}/conversations/{YYYYMM}/conv_{baseName}/`（conv.srt, meta.json, speakers.json, summary.md）
- 索引：`{user_id}/index.db`（SQLite，conversations + utterances + FTS5）

时间线数据需要关联音频上传阶段（粗粒度）和 Worker 处理阶段（细粒度），并支持 iOS App 高效查询和渐进式展示。

## Goals / Non-Goals

**Goals:**
- 提供每日时间线视图，展示录音覆盖的时间段和 conversation 边界
- 音频上传后立即生成基础时间线（低延迟），Worker 处理后增强为精确时间线（高精度）
- 支持 Worker 按需重构某日或全部时间线（数据修复/重建）
- iOS App 高效查询和本地缓存时间线数据
- 时间线数据可从音频元数据和 conversation 数据完全重建

**Non-Goals:**
- 实时流式时间线更新（WebSocket 推送）— 使用轮询即可
- 跨用户时间线聚合 — 每个用户独立
- 时间线编辑功能 — 时间线为只读派生数据
- Watch App 上展示时间线 — 仅 iOS App

## Decisions

### Decision 1: 时间线数据存储为每日 JSON 文件

**选择**: `{user_id}/timeline/{YYYY}/{MMDD}.json`，每天一个文件

**备选方案**:
- A) 存入 index.db 新表 — 查询灵活但增加 SQLite 复杂度，且不符合 "文件即数据" 的 local-first 原则
- B) 嵌入 audio metadata JSON — 分散在多个文件中，查询某日全部时间线需要扫描多个文件
- C) 每日独立 JSON 文件 ✅

**理由**: 与现有 audio/conversations 的目录结构一致，单文件读取即可获取一天的完整时间线，便于 Worker 原子更新和重建。文件体积小（每天 1-5KB），不需要数据库索引。

### Decision 2: 两阶段生成（Vault 基础 + Worker 增强）

**选择**: 混合方案 — Vault finalize 时生成基础时间线，Worker 处理完成后增强

**备选方案**:
- A) 仅 Vault 生成 — 实时但缺少 VAD/说话人等精确信息
- B) 仅 Worker 生成 — 精确但延迟高，上传后无法立即看到
- C) 混合方案 ✅

**理由**: 
- Vault finalize 时已有 `sessionStartTime`、`segments[].duration`，足以生成基础时间线（start_time, end_time, duration_ms, status=uploaded）
- Worker 转写完成后拥有 SRT 时间戳、说话人信息，可精确更新（effective_duration_ms, speakers, silence_ratio, status=processed）
- iOS App 优先展示已有数据，处理完成后自动刷新

### Decision 3: 时间线生成触发点

**选择**:
- 基础时间线：在 `POST /ingest/audio/{user_id}/{base_name}/finalize` 成功后触发
- 增强时间线：在 `POST /ingest/transcription` 成功后（后处理链完成后）触发
- 重构时间线：Worker 主动调用 Vault 的 timeline enhance API

**理由**: finalize 是音频上传完成的确认点，此时所有 segment 已就绪；transcription ingest 是 Worker 处理完成的确认点，此时 SRT 和 speakers 数据已写入。

### Decision 4: Worker 时间线重构通过 Vault API 实现

**选择**: Worker 调用 Vault 的 `POST /timeline/rebuild` API，由 Vault 扫描本地数据重新生成时间线

**备选方案**:
- A) Worker 直接读取 Vault 文件系统生成时间线 — 违反服务边界，Worker 不应直接访问 Vault 存储
- B) Worker 调用 Vault API，Vault 负责实际生成 ✅

**理由**: 时间线数据存储在 Vault 侧，Vault 拥有音频元数据和 conversation 数据的完整访问权限。Worker 仅作为触发者，实际重建逻辑在 Vault 内完成。这保持了服务边界清晰。

重构 API 设计：
- `POST /timeline/rebuild/{user_id}/{date}` — Vault 扫描该日的 audio metadata + conversations，重新生成 `{MMDD}.json`
- `POST /timeline/rebuild/{user_id}` — Vault 扫描该用户全部 audio 和 conversations，重建所有时间线文件

### Decision 5: 时间线 segment 与 conversation 的关联

**选择**: 时间线 segment 通过 `base_name` 关联音频会话，通过 `conv_id` 关联 conversation

**数据流**:
1. 基础阶段：segment 只有 `base_name`、`start_time`、`end_time`、`duration_ms`，`conv_id` 为 null，`status=uploaded`
2. 增强阶段：填充 `conv_id`（= `conv_{base_name}`）、`speakers`、`effective_duration_ms`、`silence_ratio`，`status=processed`

**理由**: base_name 是音频会话的唯一标识，conv_id 在 Worker 处理完成后才确定。两阶段关联确保基础时间线不依赖 Worker。

### Decision 6: iOS App 时间线查询和缓存策略

**选择**: iOS App 按日查询时间线，本地缓存 JSON 文件，使用 `version` 字段判断是否需要刷新

**查询流程**:
1. 打开时间线视图 → 从本地缓存加载当日数据（立即展示）
2. 后台请求 `GET /timeline/{date}` → 比较 version → 有更新则刷新 UI
3. 滑动到其他日期 → 按需加载

**缓存策略**: 保留最近 30 天的时间线缓存，超过 30 天的按需加载。

### Decision 7: 时间线 JSON Schema

```json
{
  "date": "2026-02-22",
  "version": 1,
  "updated_at": "2026-02-22T15:30:00Z",
  "segments": [
    {
      "base_name": "20260222_143000",
      "start_time": "14:30:00",
      "end_time": "14:45:30",
      "duration_ms": 930000,
      "segment_count": 2,
      "conv_id": "conv_20260222_143000",
      "status": "uploaded|processed|failed",
      "effective_duration_ms": 850000,
      "silence_ratio": 0.086,
      "speaker_count": 2,
      "speakers": ["Alice", "spk_01"]
    }
  ]
}
```

- `version`: 每次更新递增，iOS App 用于判断是否需要刷新
- `updated_at`: 最后更新时间戳
- `status`: `uploaded`（基础）→ `processed`（增强）→ `failed`（处理失败）
- 增强字段（`effective_duration_ms`, `silence_ratio`, `speaker_count`, `speakers`）在基础阶段为 null

## Risks / Trade-offs

**[时间线数据与源数据不一致]** → 时间线是派生数据，可能因 bug 或并发更新导致与音频/conversation 数据不一致。
→ 缓解：提供 rebuild API 可随时从源数据重建；时间线文件包含 version 字段便于检测过期数据。

**[Vault finalize 增加延迟]** → 生成基础时间线会增加 finalize 接口的响应时间。
→ 缓解：基础时间线生成非常轻量（读取 audio metadata + 写入小 JSON），预计增加 < 10ms。

**[Worker 增强失败导致时间线不完整]** → Worker 处理失败时，时间线停留在 `uploaded` 状态。
→ 缓解：iOS App 对 `uploaded` 状态的 segment 显示为"处理中"，用户仍可看到录音时间段；Worker 重试成功后自动更新。

**[全量重建耗时]** → 用户录音历史较长时，`POST /timeline/rebuild/{user_id}` 可能耗时较长。
→ 缓解：重建操作为异步执行，返回 202；可按日期范围分批重建。

**[跨日录音]** → 录音跨越午夜时，一个 audio session 可能跨两天。
→ 缓解：时间线 segment 归属于 `sessionStartTime` 所在的日期，不拆分跨日录音。iOS App 在次日时间线中不重复显示。

## Open Questions

- iOS App 时间线 UI 的具体交互设计（日视图 vs 周视图、缩放级别、点击 segment 的行为）需要进一步讨论
- 是否需要在 index.db 中增加时间线相关的索引表，以支持更复杂的查询（如"最近有录音的日期列表"）
- Worker 增强时间线时，VAD 分析的具体实现（webrtcvad vs silero-vad）需要在 Worker 实现阶段决定
