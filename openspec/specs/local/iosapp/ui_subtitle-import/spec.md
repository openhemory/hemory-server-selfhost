# spec.local.iosapp.ui_subtitle-import

> 导入对话字幕 sheet UI — 开始/结束时间选择、文件选择器（srt/txt/md）

## Dependencies

- `spec.local.iosapp.ui_timeline-tap-interaction`

## ADDED Requirements

### Requirement: 导入对话字幕 Sheet
iOS App SHALL 提供导入对话字幕的 sheet 界面，允许用户设置时间范围并选择文本文件。

#### Scenario: Sheet 展示
- **WHEN** 用户从时间块操作菜单选择"导入对话字幕"
- **THEN** MUST 弹出 sheet，包含以下元素：
  - 开始时间选择器（默认为点击位置取整时间）
  - 结束时间选择器（默认为开始时间 + 1 小时）
  - "选择文件"按钮
  - "导入"按钮（初始为禁用状态）
- **THEN** MUST NOT 包含"从相册导入"按钮（字幕仅支持文件选择）

#### Scenario: 时间范围调整
- **WHEN** 用户修改开始时间或结束时间
- **THEN** 结束时间 MUST 始终大于开始时间
- **THEN** 如果用户将开始时间调整到结束时间之后，MUST 自动将结束时间设为开始时间 + 1 小时

### Requirement: 字幕文件选择器
iOS App 导入字幕 sheet SHALL 支持通过系统文件选择器选择文本文件。

#### Scenario: 选择字幕文件
- **WHEN** 用户点击"选择文件"按钮
- **THEN** MUST 弹出系统文件选择器（UIDocumentPickerViewController）
- **THEN** 文件类型过滤 MUST 包含：srt、txt、md 等文本格式
- **THEN** 选择文件后 MUST 在 sheet 中显示文件名和文件大小
- **THEN** "导入"按钮 MUST 变为可用状态

### Requirement: 字幕导入按钮行为
iOS App 导入字幕 sheet SHALL 在用户点击导入按钮后存储字幕文件。

#### Scenario: 点击导入按钮
- **WHEN** 用户已选择文件且点击"导入"按钮
- **THEN** MUST 将字幕文件复制到 App 沙盒对应目录
- **THEN** MUST 关闭 sheet

#### Scenario: 导入失败
- **WHEN** 文件复制失败
- **THEN** MUST 显示错误提示（alert），说明失败原因
