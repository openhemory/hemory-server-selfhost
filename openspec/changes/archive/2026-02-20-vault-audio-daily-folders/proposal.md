## Why

当前 audio 目录按月份（YYYYMM）组织，所有录音文件平铺在月份目录下。随着每日录音数量增加，月份目录会变得臃肿，不利于按日浏览和管理。引入两层目录结构 `/YYYY/MMDD` 可以突出 daily 概念，使每天的录音自然聚合，便于用户按日期查看和管理录音文件。

## What Changes

- 将 audio 目录结构从 `{user_id}/audio/{YYYYMM}/` 改为 `{user_id}/audio/{YYYY}/{MMDD}/`
- 更新 `filesystem.py` 中的路径解析逻辑，从月份目录改为年份+日期两层目录
- 更新 audio 文件路径生成函数，适配新的两层目录结构
- 保持文件命名规则不变：主录音 `{baseName}.aac`，子片段 `{baseName}_NN.aac`，元数据 `{baseName}.json`
- 确保 ingest 链路和 API 层使用新的路径逻辑

## Capabilities

### New Capabilities
无新增能力，仅重构现有目录结构。

### Modified Capabilities
- `inf_storage`: 修改 audio 目录路径解析规则，从单层月份目录改为两层年份+日期目录

## Impact

- **Vault 代码**：`vault/src/hemory_vault/core_data/filesystem.py` 中的 `audio_dir_path`、`audio_file_path`、`audio_metadata_path` 函数需要修改
- **Ingest 链路**：`vault/src/hemory_vault/ingest/` 模块调用 filesystem 函数的地方需要验证兼容性
- **测试**：`vault/tests/test_filesystem.py` 需要更新测试用例
- **数据迁移**：已有用户的 audio 目录需要迁移脚本（或文档说明手动迁移）
- **向后兼容**：新代码需要能读取旧目录结构的文件（可选，取决于是否需要平滑过渡）
