# Azure Segment Upload

> spec.local.watchapp.inf.azure-segment-upload

## Purpose

定义 Azure 分段上传的规范，确保 15 分钟上传机制不影响录音逻辑，并提供可靠的失败重试机制。

## Requirements

### Requirement: 15 分钟上传不得影响录音拆分
15 分钟 Azure 上传 MUST 不干扰 55 分钟子录音拆分与主/子文件命名规则。

#### Scenario: 上传触发不影响子录音生成
- **WHEN** 录音进行中触发 15 分钟上传
- **THEN** 当前录音继续进行且不会生成新的子录音或重置主/子文件命名

### Requirement: 上传时文件必须可读且存在
上传前系统 MUST 校验待上传文件存在且可读，不满足条件时 MUST 进入失败处理与重试队列，不得产生永久失败的 File not found。

#### Scenario: 文件不存在时进入重试队列
- **WHEN** 上传触发时发现文件不存在或不可读
- **THEN** 该上传任务进入离线/重试队列并记录失败原因

### Requirement: 离线缓存队列可重试且幂等
离线或上传失败时，系统 MUST 将任务加入可重试队列，并以 blobName 去重，避免重复任务堆积。

#### Scenario: 同一文件重复失败只保留一个队列项
- **WHEN** 同一 blobName 连续上传失败
- **THEN** 队列中仅保留一个对应任务并更新重试计数
