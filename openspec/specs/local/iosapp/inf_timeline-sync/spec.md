# spec.local.iosapp.inf_timeline-sync

> iOS App 时间线数据同步和本地缓存

## Dependencies

- `spec.domain.sync.timeline-data-model`
- `spec.local.vault.app_timeline-query`

## ADDED Requirements

### Requirement: 时间线数据本地缓存
iOS App SHALL 将时间线数据缓存到本地文件系统。

#### Scenario: 缓存存储路径
- **WHEN** 缓存时间线数据
- **THEN** MUST 存储在 App 的 Documents 目录下：`timeline/{YYYY}/{MMDD}.json`
- **THEN** 文件格式 MUST 与 Vault 返回的 JSON 格式一致

#### Scenario: 缓存读取优先
- **WHEN** 用户打开某日时间线视图
- **THEN** MUST 先从本地缓存加载数据并立即展示
- **THEN** 同时后台请求服务端最新数据

#### Scenario: 缓存过期策略
- **WHEN** 本地缓存的时间线文件超过 30 天未更新
- **THEN** MUST 自动清理该缓存文件，下次访问时从服务端重新加载

### Requirement: 增量同步
iOS App SHALL 使用 version 字段实现增量同步，避免不必要的数据传输。

#### Scenario: 版本比较同步
- **WHEN** 后台请求某日时间线数据
- **THEN** MUST 携带本地缓存的 version 值（通过 `If-None-Match` 请求头）
- **THEN** 若服务端返回 304，MUST 保持本地缓存不变
- **THEN** 若服务端返回 200，MUST 更新本地缓存并刷新 UI

#### Scenario: 无本地缓存
- **WHEN** 本地没有某日的缓存数据
- **THEN** MUST 不携带 `If-None-Match` 请求头，获取完整数据

#### Scenario: 网络不可用
- **WHEN** 网络不可用
- **THEN** MUST 仅展示本地缓存数据
- **THEN** MUST 在 UI 上标注"离线模式"

### Requirement: 日历视图数据预加载
iOS App SHALL 预加载日期范围数据用于日历标记。

#### Scenario: 预加载当月数据
- **WHEN** 用户打开时间线视图
- **THEN** MUST 调用 `GET /timeline/range` 获取当月所有日期的摘要数据
- **THEN** 用于日期选择器中标记有录音的日期

#### Scenario: 切换月份预加载
- **WHEN** 用户在日期选择器中切换到其他月份
- **THEN** MUST 按需加载该月的 range 数据

### Requirement: 后台刷新
iOS App SHALL 在特定时机自动刷新时间线数据。

#### Scenario: App 进入前台刷新
- **WHEN** App 从后台进入前台
- **THEN** MUST 自动刷新当前显示日期的时间线数据

#### Scenario: 上传完成后刷新
- **WHEN** Watch App 上传音频完成（通过 WatchConnectivity 通知）
- **THEN** MUST 自动刷新今天的时间线数据

#### Scenario: 下拉刷新
- **WHEN** 用户在时间线视图下拉触发刷新
- **THEN** MUST 调用 `refreshTimeline()` 并行刷新时间线数据、健康数据和日历事件
- **THEN** 时间线刷新 MUST 携带 `If-None-Match`（version）实现增量同步
- **THEN** 健康数据和日历事件 MUST 使用 `forceRefresh: true` 跳过缓存
- **THEN** `refreshTimeline()` MUST 递增 `loadGeneration` 以确保并发安全
