# spec.domain.sync.timeline-data-model

> 时间线数据模型定义：JSON schema、时间段表示、状态字段、版本控制

## ADDED Requirements

### Requirement: 时间线每日 JSON 文件格式
时间线数据 SHALL 以每日一个 JSON 文件的形式存储，路径为 `{user_id}/timeline/{YYYY}/{MMDD}.json`。

#### Scenario: JSON 文件顶层结构
- **WHEN** 读取某日的时间线文件
- **THEN** 文件 MUST 包含以下顶层字段：
  - `date`：日期字符串，格式 `YYYY-MM-DD`
  - `version`：整数，每次更新递增，用于客户端判断是否需要刷新
  - `updated_at`：ISO 8601 时间戳，最后更新时间
  - `segments`：数组，该日所有录音时间段

#### Scenario: 空日期文件
- **WHEN** 某日没有任何录音
- **THEN** MUST NOT 创建该日的时间线文件；查询时返回空 segments 数组

### Requirement: 时间线 Segment 数据结构
每个 segment SHALL 表示一个录音会话在时间线上的覆盖区间。

#### Scenario: 基础阶段 segment 字段
- **WHEN** Vault 在音频上传 finalize 后生成基础时间线
- **THEN** segment MUST 包含以下字段：
  - `base_name`：字符串，音频会话标识（`YYYYMMDD_HHmmss`）
  - `start_time`：字符串，当日起始时间（`HH:mm:ss`）
  - `end_time`：字符串，当日结束时间（`HH:mm:ss`）
  - `duration_ms`：整数，总时长（毫秒）
  - `segment_count`：整数，音频分段数量
  - `conv_id`：字符串或 null，关联的 conversation ID（基础阶段为 null）
  - `status`：字符串，值为 `uploaded`
- **THEN** 增强字段 MUST 为 null：`effective_duration_ms`、`silence_ratio`、`speaker_count`、`speakers`

#### Scenario: 增强阶段 segment 字段
- **WHEN** Worker 处理完成后增强时间线
- **THEN** segment MUST 更新以下字段：
  - `conv_id`：填充为 `conv_{base_name}`
  - `status`：更新为 `processed`
  - `effective_duration_ms`：整数，有效录音时长（去除静音，毫秒）
  - `silence_ratio`：浮点数，静音占比（0.0-1.0）
  - `speaker_count`：整数，说话人数量
  - `speakers`：字符串数组，说话人名称列表（已识别用姓名，未识别用 `spk_NN`）

#### Scenario: 处理失败 segment
- **WHEN** Worker 处理该音频会话失败
- **THEN** segment 的 `status` MUST 更新为 `failed`，增强字段保持 null

### Requirement: Segment 状态流转
segment 的 status 字段 SHALL 遵循严格的状态流转规则。

#### Scenario: 状态值枚举
- **WHEN** 读取或写入 segment 的 status 字段
- **THEN** 值 MUST 为以下之一：`uploaded`、`processed`、`failed`

#### Scenario: 状态流转方向
- **WHEN** 更新 segment 状态
- **THEN** MUST 遵循：`uploaded` → `processed` 或 `uploaded` → `failed`
- **THEN** `processed` 和 `failed` 状态可通过 rebuild 操作重置为任意状态

### Requirement: 时间线版本控制
时间线文件 SHALL 通过 version 字段支持增量同步。

#### Scenario: version 递增
- **WHEN** 时间线文件内容发生任何变更（新增 segment、更新 segment 状态、rebuild）
- **THEN** `version` 字段 MUST 递增 1，`updated_at` MUST 更新为当前时间

#### Scenario: 客户端版本比较
- **WHEN** iOS App 请求时间线数据并携带本地缓存的 version
- **THEN** 若服务端 version 与客户端一致，MUST 返回 304 Not Modified

### Requirement: 跨日录音归属
录音会话 SHALL 归属于 sessionStartTime 所在的日期。

#### Scenario: 录音不跨日
- **WHEN** 录音会话的 start_time 和 end_time 在同一天
- **THEN** segment MUST 出现在该日的时间线文件中

#### Scenario: 录音跨日
- **WHEN** 录音会话跨越午夜（start_time 在 Day1，end_time 在 Day2）
- **THEN** segment MUST 仅出现在 Day1 的时间线文件中，`end_time` 可超过 `24:00:00`
- **THEN** Day2 的时间线文件 MUST NOT 包含该 segment 的重复条目

### Requirement: Segment 排序
时间线文件中的 segments 数组 SHALL 按时间排序。

#### Scenario: segments 排序规则
- **WHEN** 读取时间线文件的 segments 数组
- **THEN** segments MUST 按 `start_time` 升序排列
