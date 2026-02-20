## Context

当前 vault 的 audio 目录按月份组织：`{user_id}/audio/{YYYYMM}/`，所有录音文件平铺在月份目录下。随着用户每日录音数量增加，单个月份目录会包含数十甚至上百个文件，不利于按日期浏览和管理。

本次重构将目录结构改为两层：`{user_id}/audio/{YYYY}/{MMDD}/`，使每天的录音自然聚合在独立的日期目录下，突出 daily 概念。

**当前实现**：
- `filesystem.py` 中的 `audio_dir_path()` 函数从 baseName 解析出月份（YYYYMM）
- `audio_file_path()` 和 `audio_metadata_path()` 基于月份目录生成完整路径
- Ingest 链路调用这些函数写入音频文件和元数据

**约束**：
- 文件命名规则保持不变：`{baseName}.aac`、`{baseName}_NN.aac`、`{baseName}.json`
- baseName 格式固定为 `YYYYMMDD_HHmmss`（由 watchapp 生成）
- 需要考虑已有用户数据的迁移

## Goals / Non-Goals

**Goals:**
- 将 audio 目录从单层月份结构改为两层年份+日期结构
- 修改 `filesystem.py` 中的路径解析逻辑，适配新目录结构
- 确保 ingest 链路和所有调用方兼容新路径
- 更新相关测试用例

**Non-Goals:**
- 不修改文件命名规则（baseName、segment 后缀、扩展名保持不变）
- 不自动迁移已有用户数据（提供迁移脚本或文档说明）
- 不改变 conversations 目录结构（仍为 `YYYYMM/conv_xxx/`）

## Decisions

### Decision 1: 路径解析逻辑修改

**选择**：修改 `parse_audio_base_name()` 返回值，增加 `year` 字段；修改 `audio_dir_path()` 生成 `{YYYY}/{MMDD}/` 路径。

**理由**：
- 最小化改动范围，只需修改 `filesystem.py` 中的 3 个函数
- 上层调用方（ingest 链路、API）无需修改，因为它们通过 `audio_file_path()` 和 `audio_metadata_path()` 获取完整路径
- 保持函数签名不变，只改变内部实现

**替代方案**：
- 方案 A：增加新函数 `audio_dir_path_v2()`，保留旧函数向后兼容 → 拒绝，增加维护负担
- 方案 B：在 Storage Backend 层做路径映射 → 拒绝，违反单一职责原则

### Decision 2: 目录层级为 YYYY/MMDD

**选择**：第一层为 4 位年份（YYYY），第二层为 4 位月日（MMDD）。

**理由**：
- 年份作为第一层，自然隔离不同年份的数据，便于按年归档或清理
- MMDD 作为第二层，直观表示日期，便于人类浏览（如 `2026/0129/` 表示 1 月 29 日）
- 避免过深的目录层级（如 YYYY/MM/DD 三层）

**替代方案**：
- 方案 A：YYYYMM/DD 两层 → 拒绝，第一层仍为月份，未突出年份概念
- 方案 B：YYYY/MM/DD 三层 → 拒绝，目录层级过深，路径过长

### Decision 3: 不自动迁移已有数据

**选择**：新代码只处理新数据，已有数据保持原目录结构，提供独立的迁移脚本。

**理由**：
- 避免在 vault 启动时自动扫描和迁移，影响性能
- 用户可选择是否迁移，或仅迁移部分数据
- 降低风险，迁移失败不影响 vault 正常运行

**替代方案**：
- 方案 A：vault 启动时自动检测并迁移 → 拒绝，启动时间不可控
- 方案 B：读取时兼容旧路径，写入时使用新路径 → 可选，作为平滑过渡方案

### Decision 4: 测试策略

**选择**：更新 `test_filesystem.py` 中的路径断言，增加边界测试（跨年、跨月）。

**理由**：
- 确保路径解析逻辑正确
- 覆盖年份边界（如 2025/1231 → 2026/0101）

## Risks / Trade-offs

### Risk 1: 已有数据路径不一致

**风险**：新旧数据分散在不同目录结构下，查询时需要兼容两种路径。

**缓解**：
- 短期：提供迁移脚本，建议用户在升级后执行迁移
- 长期：在读取逻辑中增加 fallback，优先查找新路径，找不到时尝试旧路径

### Risk 2: 迁移脚本执行失败

**风险**：迁移过程中文件移动失败，导致数据丢失或重复。

**缓解**：
- 迁移脚本先复制后删除（而非直接移动）
- 提供 `--dry-run` 模式，预览迁移操作
- 记录迁移日志，便于回滚

### Risk 3: Ingest 链路调用方未测试

**风险**：虽然函数签名不变，但路径变化可能触发未预见的问题（如权限、磁盘空间）。

**缓解**：
- 在测试环境完整运行 ingest 链路，验证音频上传和元数据写入
- 增加集成测试，覆盖完整的音频摄入流程

## Migration Plan

### 阶段 1：代码修改和测试
1. 修改 `filesystem.py` 中的 `parse_audio_base_name()`、`audio_dir_path()`
2. 更新 `test_filesystem.py` 测试用例
3. 运行完整测试套件，确保无回归

### 阶段 2：迁移脚本开发
1. 编写 `migrate_audio_dirs.py` 脚本，扫描 `audio/{YYYYMM}/` 目录
2. 按 baseName 解析日期，移动文件到 `audio/{YYYY}/{MMDD}/`
3. 提供 `--dry-run` 和 `--user` 参数

### 阶段 3：部署和迁移
1. 部署新代码到测试环境，验证新录音写入新路径
2. 在测试环境执行迁移脚本，验证旧数据迁移成功
3. 生产环境部署，建议用户执行迁移（可选）

### 回滚策略
- 如果新代码有问题，回滚到旧版本，新路径的数据可手动移回旧路径
- 迁移脚本保留原文件副本，可快速恢复

## Open Questions

1. **是否需要在读取时兼容旧路径？**  
   如果需要平滑过渡，可在 `audio_file_path()` 中增加 fallback 逻辑：优先查找新路径，找不到时尝试旧路径。

2. **迁移脚本是否需要集成到 vault CLI？**  
   可考虑增加 `hemory-vault migrate-audio --user {user_id}` 命令，便于用户执行。

3. **是否需要在 index.db 中记录 audio 文件路径？**  
   当前 index.db 不索引 audio 文件，如果未来需要查询音频文件列表，可考虑增加 audio_files 表。
