## Why

每日时间线是核心功能，让用户清晰看到每天什么时候有录音、什么人说了什么、conversation 覆盖了哪些时间段。当前系统缺少时间维度的可视化，用户无法快速了解录音分布和对话密度。

## What Changes

- **新增 iOS App 时间线 UI**：在主界面展示每日时间线视图，显示录音覆盖的时间段、说话人、conversation 边界
- **新增 Vault 时间线数据生成**：在音频上传时生成基础时间线数据（`{user_id}/timeline/{YYYY}/{MMDD}.json`），包含上传时间戳和音频时长
- **新增 Worker 时间线增强**：在音频处理完成后，基于 VAD 分析更新时间线数据，添加有效录音片段、静音比例、说话人数量等元数据
- **新增 Vault 时间线查询 API**：提供 `GET /timeline/{user_id}/{date}` 接口，返回指定日期的时间线数据
- **新增 Worker 时间线重构 API**：Worker 提供重构指定用户某日时间线或全部时间线的接口，用于数据修复和重建场景
- **修改 iOS App 数据同步**：增加时间线数据的本地缓存和增量同步机制

## Capabilities

### New Capabilities
- `timeline-data-model`: 时间线数据模型定义（JSON schema、时间段表示、状态字段）
- `timeline-generation-vault`: Vault 在音频上传时生成基础时间线数据
- `timeline-enhancement-worker`: Worker 在音频处理后增强时间线数据（VAD 分析、有效片段提取）
- `timeline-rebuild-worker`: Worker 提供时间线重构能力（重构指定用户某日时间线或全部时间线）
- `timeline-query-api`: Vault 提供时间线查询 API（按日期、按时间范围）
- `timeline-ui-iosapp`: iOS App 时间线视图（日视图、周视图、时间轴交互）
- `timeline-sync-iosapp`: iOS App 时间线数据同步和本地缓存

### Modified Capabilities
- `spec.local.vault.app_ingest`: 扩展音频上传接口，在上传完成后生成时间线数据
- `spec.local.vault.inf_storage`: 扩展存储结构，增加 `timeline/` 功能域目录
- `spec.local.worker.dom_transcribe`: 扩展转写流程，在处理完成后回写时间线增强数据

## Impact

**新增代码**:
- `vault/src/hemory_vault/timeline/`: 时间线数据生成和查询模块
- `vault/src/hemory_vault/timeline/models.py`: 时间线数据模型
- `vault/src/hemory_vault/timeline/generator.py`: 基础时间线生成器
- `vault/src/hemory_vault/timeline/api.py`: 时间线查询 API
- `worker/src/hemory_worker/timeline/`: 时间线增强模块
- `worker/src/hemory_worker/timeline/enhancer.py`: VAD 分析和时间线增强
- `app/Hemory/Domain/Entities/Timeline.swift`: 时间线实体
- `app/Hemory/Data/Services/TimelineService.swift`: 时间线数据服务
- `app/Hemory/Presentation/Views/TimelineView.swift`: 时间线 UI 视图
- `app/Hemory/Presentation/ViewModels/TimelineViewModel.swift`: 时间线 ViewModel

**修改代码**:
- `vault/src/hemory_vault/ingest/api.py`: 音频上传接口增加时间线生成调用
- `vault/src/hemory_vault/core_data/filesystem.py`: 扩展用户空间初始化，创建 `timeline/` 目录
- `worker/src/hemory_worker/pipeline.py`: 音频处理流水线增加时间线增强步骤

**API 变更**:
- Vault 新增 API：`GET /timeline/{user_id}/{date}` (查询指定日期的时间线数据)
- Vault 新增 API：`GET /timeline/{user_id}/range?start={date}&end={date}` (查询日期范围的时间线数据)
- Vault 内部 API：`POST /internal/timeline/enhance` (Worker 回写时间线增强数据)
- Worker 新增 API：`POST /timeline/rebuild/{user_id}/{date}` (重构指定用户某日的时间线)
- Worker 新增 API：`POST /timeline/rebuild/{user_id}` (重构指定用户的全部时间线)

**数据结构变更**:
- 新增目录：`{user_id}/timeline/{YYYY}/{MMDD}.json`
- 时间线 JSON 格式：
  ```json
  {
    "date": "2026-02-22",
    "segments": [
      {
        "start_time": "14:30:00",
        "end_time": "14:45:30",
        "duration_ms": 930000,
        "conv_id": "conv_20260222_143000",
        "status": "processed",
        "effective_duration_ms": 850000,
        "silence_ratio": 0.086,
        "speaker_count": 2,
        "speakers": ["Alice", "spk_01"]
      }
    ],
    "version": 1
  }
  ```

**依赖变更**:
- Worker 新增依赖：`webrtcvad` 或 `silero-vad`（VAD 分析）
- iOS App 无新增依赖

**部署影响**:
- Vault 需确保 `timeline/` 目录的读写权限
- Worker 需配置时间线增强开关（可选功能）
- iOS App 需增加时间线数据的本地存储空间（预估每天 1-5KB）
