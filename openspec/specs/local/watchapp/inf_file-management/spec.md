# spec.local.watchapp.inf.file-management

> 存储管理：文件命名规范、临时文件恢复、目录结构

## Requirements

### Requirement: 临时文件命名与生命周期
录音临时文件 MUST 使用 `_` 前缀标记，完成后移除前缀移入正式目录。

#### Scenario: 临时文件命名
- **WHEN** 开始新录音
- **THEN** MUST 在录音目录创建以 `_` 开头的临时文件（如 `_20260226_114112.aac`）
- **THEN** 录音完成后 MUST 移除 `_` 前缀，移入正式目录

#### Scenario: 孤儿文件恢复排除活跃录音
- **WHEN** App 启动时执行 fixOrphanedRecordings 扫描临时目录
- **GIVEN** 当前有正在进行的录音（pendingFileName 非空）
- **THEN** MUST 将当前录音的临时文件（`_` + pendingFileName）从孤儿文件列表中排除
- **THEN** MUST NOT 对活跃录音的临时文件执行恢复、移动或删除操作
- **THEN** 仅处理非活跃的孤儿临时文件

### Requirement: 录音目录结构
Watch App MUST 使用统一的目录结构管理录音文件。

#### Scenario: 目录布局
- **WHEN** App 初始化存储
- **THEN** 临时录音文件存放在 `Application Support/Hemory/recordings/`（以 `_` 前缀区分）
- **THEN** 正式录音文件存放在同一目录（无 `_` 前缀）
- **THEN** 元数据 JSON 文件与录音文件同目录
