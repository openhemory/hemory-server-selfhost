# spec.local.vault.dom_voiceprint

> 声纹档案管理与识别，负责声纹注册、存储、检索和说话人识别（从 Worker 移入 vault）
>
> **注意**：本 spec 只定义声纹管理的接口和行为。声纹向量的底层存储方案（向量数据库选型等）将在独立 change 中规划。

## Purpose

管理用户声纹档案库，提供声纹注册、匹配、命名等功能，支持跨会话的说话人识别。

## Requirements

### Requirement: 声纹档案库管理
vault SHALL 维护全局声纹档案库（`voiceprints/` 功能域目录），管理所有已注册的声纹。

#### Scenario: 声纹档案库初始化
- **WHEN** vault 首次启动且用户的 `voiceprints/` 目录不存在
- **THEN** MUST 创建 `voiceprints/` 目录和空的 `registry.json`

#### Scenario: 声纹注册
- **WHEN** 从新会话中检测到未匹配的说话人声纹
- **THEN** MUST 生成 voiceprint_id（格式 `vp_NNN`），持久化声纹向量（存储方式由底层实现决定），在 `registry.json` 中注册（voiceprint_id、name=null、created_at）

#### Scenario: 声纹命名
- **WHEN** 用户为某个 voiceprint_id 设置姓名
- **THEN** MUST 更新 `registry.json` 中对应条目的 name 字段，并更新 index.db speakers 表

#### Scenario: 声纹档案列表
- **WHEN** 请求所有声纹档案
- **THEN** MUST 返回所有条目，包含 voiceprint_id、name、创建时间、出现会话数

### Requirement: 说话人识别（声纹匹配）
vault SHALL 对新会话的音频执行声纹匹配，识别说话人身份。

#### Scenario: 自动声纹匹配
- **WHEN** 新会话数据摄入完成
- **THEN** vault MUST 异步执行声纹匹配：提取各 spk_NN 的音频片段 → 计算声纹向量 → 与已有声纹比对

#### Scenario: 匹配成功
- **WHEN** 某 spk_NN 的声纹与已注册声纹匹配（相似度超过阈值）
- **THEN** MUST 更新该会话 speakers.json 中对应 spk_NN 的 name 和 voiceprint_id

#### Scenario: 匹配失败（新说话人）
- **WHEN** 某 spk_NN 的声纹与所有已注册声纹均不匹配
- **THEN** MUST 注册为新声纹（name=null），更新 speakers.json 中的 voiceprint_id

#### Scenario: 匹配完成后更新索引
- **WHEN** 声纹匹配全部完成
- **THEN** MUST 更新 index.db speakers 表和 utterances 表中的 speaker 关联

### Requirement: 声纹模型管理
vault SHALL 管理声纹识别所需的推理模型。

#### Scenario: 模型预加载
- **WHEN** vault 启动且声纹匹配已启用
- **THEN** MUST 预加载声纹推理模型到内存

#### Scenario: GPU 优先
- **WHEN** 系统有可用 GPU
- **THEN** MUST 优先使用 GPU 进行声纹推理

#### Scenario: 模型不可用
- **WHEN** 声纹模型文件缺失
- **THEN** vault MUST 正常启动但跳过声纹匹配，记录警告日志，其他服务不受影响

### Requirement: 声纹匹配配置
vault SHALL 支持声纹匹配的可配置参数。

#### Scenario: 相似度阈值
- **WHEN** 配置文件中指定 `voiceprint_threshold`
- **THEN** MUST 使用指定阈值判断声纹匹配；未指定时 MUST 使用默认值 0.75

#### Scenario: 禁用声纹匹配
- **WHEN** 配置文件中指定 `voiceprint_enabled: false`
- **THEN** vault MUST 跳过声纹匹配步骤，speakers.json 中 voiceprint_id 保持 null
