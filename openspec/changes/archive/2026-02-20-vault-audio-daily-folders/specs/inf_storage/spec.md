## ADDED Requirements

### Requirement: Audio 目录两层结构（按年份和日期）
vault SHALL 将 audio 目录从单层月份结构改为两层年份+日期结构，突出 daily 概念。

#### Scenario: Audio 目录路径格式
- **WHEN** 解析 audio baseName（格式 `YYYYMMDD_HHmmss`）
- **THEN** MUST 生成路径 `{user_id}/audio/{YYYY}/{MMDD}/`，其中 YYYY 为年份，MMDD 为月日

#### Scenario: Audio 文件路径生成
- **WHEN** 生成 audio 文件路径
- **THEN** 主录音文件 MUST 为 `{user_id}/audio/{YYYY}/{MMDD}/{baseName}.aac`
- **THEN** 子片段文件 MUST 为 `{user_id}/audio/{YYYY}/{MMDD}/{baseName}_{NN}.aac`
- **THEN** 元数据文件 MUST 为 `{user_id}/audio/{YYYY}/{MMDD}/{baseName}.json`

#### Scenario: 同一天的录音聚合
- **WHEN** 查看某一天的录音文件
- **THEN** 该天所有录音 MUST 位于同一个 `{YYYY}/{MMDD}/` 目录下

#### Scenario: 跨年份目录隔离
- **WHEN** 录音跨越不同年份
- **THEN** 不同年份的录音 MUST 位于不同的 `{YYYY}/` 目录下

#### Scenario: baseName 格式验证
- **WHEN** 解析 audio baseName
- **THEN** MUST 验证格式为 `YYYYMMDD_HHmmss`（8 位日期 + 下划线 + 6 位时间）
- **THEN** 格式无效时 MUST 抛出 ValueError

#### Scenario: 目录自动创建
- **WHEN** 写入 audio 文件或元数据
- **THEN** 对应的 `{YYYY}/{MMDD}/` 目录不存在时 MUST 自动创建
