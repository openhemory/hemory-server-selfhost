## 1. Vault 存储层扩展

- [x] 1.1 在 `filesystem.py` 的 `init_user_space` 和 `verify_user_space` 中增加 `{user_id}/timeline/` 目录创建
- [x] 1.2 新增 `filesystem.py` 中时间线路径辅助函数：`timeline_dir_path(user_id, base_name) -> str`、`timeline_file_path(user_id, date_str) -> str`
- [x] 1.3 新增 `filesystem.py` 中时间线文件读写函数：`read_timeline(backend, user_id, date_str)`、`write_timeline_locked(backend, user_id, date_str, data)`（带文件锁）
- [x] 1.4 为时间线读写函数编写单元测试

## 2. Vault 时间线数据模型

- [x] 2.1 新建 `vault/src/hemory_vault/timeline/` 模块目录和 `__init__.py`
- [x] 2.2 新建 `timeline/models.py`：定义 Pydantic 模型 `TimelineSegment`、`DailyTimeline`、`TimelineEnhanceRequest`、`TimelineRebuildRequest`、`TimelineRangeResponse`
- [x] 2.3 为数据模型编写单元测试（序列化/反序列化、状态枚举校验）

## 3. Vault 基础时间线生成

- [x] 3.1 新建 `timeline/generator.py`：实现 `generate_base_timeline_segment(backend, user_id, base_name)` 从 audio metadata 提取时间信息
- [x] 3.2 实现 `upsert_timeline_segment(backend, user_id, date_str, segment)` 带文件锁的 segment 插入/更新逻辑
- [x] 3.3 在 `ingest/api.py` 的 `finalize_audio_upload` 端点中，finalize 成功后调用基础时间线生成（失败不阻塞 finalize）
- [x] 3.4 为基础时间线生成编写集成测试（finalize → 验证时间线文件生成）

## 4. Vault 时间线增强

- [x] 4.1 新建 `timeline/enhancer.py`：实现 `enhance_timeline_segment(backend, user_id, base_name, enhance_data)` 更新 segment 增强字段和 status
- [x] 4.2 在 `ingest/chain.py` 的后处理链中增加时间线增强步骤（声纹匹配完成后执行）
- [x] 4.3 实现从 conv.srt 计算 effective_duration_ms 和 silence_ratio 的辅助函数
- [x] 4.4 实现从 speakers.json 读取说话人列表的辅助函数
- [x] 4.5 为时间线增强编写集成测试（transcription ingest → 后处理链 → 验证时间线更新）

## 5. Vault 时间线查询 API

- [x] 5.1 新建 `timeline/api.py`：实现 `GET /timeline/{date}` 端点（支持 If-None-Match 条件请求）
- [x] 5.2 实现 `GET /timeline/range` 端点（日期范围摘要查询，默认 30 天）
- [x] 5.3 在 `create_app()` 中注册时间线路由
- [x] 5.4 为查询 API 编写测试（正常查询、304 缓存、空日期、范围查询）

## 6. Vault 时间线内部 API

- [x] 6.1 实现 `POST /internal/timeline/enhance` 端点（接收 Worker 增强数据）
- [x] 6.2 实现 `POST /timeline/rebuild` 端点（接收重建请求，支持单日和全量）
- [x] 6.3 实现重建逻辑：扫描 audio metadata + conversations 目录，重新生成时间线文件
- [x] 6.4 全量重建支持异步执行（返回 202），清理孤立时间线文件
- [x] 6.5 为内部 API 编写测试（增强、单日重建、全量重建）

## 7. Worker 时间线增强集成

- [x] 7.1 在 Worker 的音频处理流水线中，转写提交成功后提取增强数据（从 SRT 计算 effective_duration_ms、silence_ratio、speaker_count、speakers）
- [x] 7.2 调用 Vault `POST /internal/timeline/enhance` 提交增强数据
- [x] 7.3 增强调用失败时记录警告日志，不阻塞主流程
- [x] 7.4 为 Worker 时间线增强编写单元测试

## 8. Worker 时间线重构 API

- [x] 8.1 在 Worker 中实现 `POST /timeline/rebuild/{user_id}/{date}` 端点，调用 Vault rebuild API
- [x] 8.2 实现 `POST /timeline/rebuild/{user_id}` 端点（全量重构），调用 Vault rebuild API
- [x] 8.3 添加认证校验（共享密钥或 JWT）
- [x] 8.4 为重构 API 编写测试

## 9. iOS App 时间线数据层

- [x] 9.1 新建 `Hemory/Domain/Entities/Timeline.swift`：定义 `DailyTimeline`、`TimelineSegment` 实体（对应 Vault JSON schema）
- [x] 9.2 新建 `Hemory/Domain/Repositories/TimelineRepository.swift`：定义 Protocol
- [x] 9.3 新建 `Hemory/Data/Services/TimelineService.swift`：实现时间线 API 调用（GET /timeline/{date}、GET /timeline/range），支持 If-None-Match 条件请求
- [x] 9.4 实现本地缓存管理：Documents/timeline/{YYYY}/{MMDD}.json 读写、30 天过期清理
- [x] 9.5 在 DIContainer 中注册 TimelineService

## 10. iOS App 时间线 UI

- [x] 10.1 新建 `Hemory/Presentation/ViewModels/TimelineViewModel.swift`：使用 @Observable，管理当前日期、时间线数据、加载状态
- [x] 10.2 新建 `Hemory/Presentation/Views/TimelineView.swift`：24 小时时间轴视图，segment 色块展示
- [x] 10.3 实现 segment 状态样式区分（uploaded=半透明、processed=正常、failed=警告）
- [x] 10.4 实现说话人颜色区分显示
- [x] 10.5 实现日期导航（左右滑动切换、日期选择器、有录音日期标记）
- [x] 10.6 实现 segment 点击交互（processed→跳转 conversation、uploaded→提示处理中、failed→重试）
- [x] 10.7 实现当日摘要信息展示（录音会话数、总时长、说话人数）
- [x] 10.8 实现空状态提示

## 11. iOS App 时间线同步

- [x] 11.1 实现 App 进入前台时自动刷新当前日期时间线
- [x] 11.2 实现 Watch 上传完成后自动刷新今天时间线（WatchConnectivity 通知）
- [x] 11.3 实现日历视图月份数据预加载（range API）
- [x] 11.4 实现离线模式标注

## 12. 端到端测试

- [x] 12.1 Vault 端到端：音频上传 → finalize → 验证基础时间线 → transcription ingest → 验证增强时间线
- [x] 12.2 Vault 端到端：rebuild 单日 → 验证时间线重建正确
- [x] 12.3 Vault 端到端：rebuild 全量 → 验证所有时间线重建正确，孤立文件清理
