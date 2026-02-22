# spec.local.vault.inf_storage

> vault 存储基础设施 — 时间线目录扩展

## MODIFIED Requirements

### Requirement: 用户数据空间初始化
vault SHALL 为每个用户创建标准的功能域目录结构。

#### Scenario: 用户空间初始化
- **WHEN** 首次为某 user_id 创建数据空间
- **THEN** MUST 创建以下结构：
  - `{user_id}/hemory.md`（全局用户上下文，空模板）
  - `{user_id}/index.db`（SQLite 索引）
  - `{user_id}/conversations/`（会话转写功能域）
  - `{user_id}/audio/`（音频存储功能域）
  - `{user_id}/voiceprints/`（声纹档案功能域，含空 `registry.json`）
  - `{user_id}/timeline/`（时间线功能域）

#### Scenario: 用户空间已存在
- **WHEN** 用户目录已存在
- **THEN** MUST 校验目录结构完整性，缺失的功能域目录（含 `timeline/`）MUST 自动补建

#### Scenario: 预留功能域目录
- **WHEN** 未来需要新增功能域（如 notes/、documents/）
- **THEN** 只需在用户目录下创建新子目录，MUST NOT 影响已有功能域数据

## ADDED Requirements

### Requirement: 时间线目录管理
vault SHALL 在 `timeline/` 功能域下按年/日管理时间线 JSON 文件。

#### Scenario: 时间线目录结构
- **WHEN** 写入时间线数据
- **THEN** MUST 存储在 `{user_id}/timeline/{YYYY}/{MMDD}.json`
- **THEN** 年份目录 `{YYYY}/` MUST 在首次写入时自动创建

#### Scenario: 时间线文件读取
- **WHEN** 读取某日时间线
- **THEN** MUST 通过 Storage Backend 接口读取 `{user_id}/timeline/{YYYY}/{MMDD}.json`

#### Scenario: 时间线文件删除
- **WHEN** rebuild 操作发现某日无数据
- **THEN** MUST 通过 Storage Backend 接口删除对应的 `{MMDD}.json` 文件

#### Scenario: 时间线目录扫描
- **WHEN** 需要列出用户所有有时间线数据的日期
- **THEN** MUST 扫描 `{user_id}/timeline/` 下所有 `{YYYY}/{MMDD}.json` 文件
