# spec.local.iosapp.ui_audio-import

> 导入录音 sheet UI — 开始/结束时间选择、文件选择器、相册视频选择器

## Dependencies

- `spec.local.iosapp.ui_timeline-tap-interaction`
- `spec.local.iosapp.app_audio-import-processor`

## ADDED Requirements

### Requirement: 导入录音 Sheet
iOS App SHALL 提供导入录音的 sheet 界面，允许用户设置时间范围并选择音视频文件。

#### Scenario: Sheet 展示
- **WHEN** 用户从时间块操作菜单选择"导入录音"
- **THEN** MUST 弹出 sheet，包含以下元素：
  - 开始时间选择器（默认为点击位置取整时间）
  - 结束时间选择器（默认为开始时间 + 1 小时）
  - "选择文件"按钮
  - "从相册导入"按钮
  - "导入"按钮（初始为禁用状态）

#### Scenario: 时间范围调整
- **WHEN** 用户修改开始时间或结束时间
- **THEN** 结束时间 MUST 始终大于开始时间
- **THEN** 如果用户将开始时间调整到结束时间之后，MUST 自动将结束时间设为开始时间 + 1 小时

#### Scenario: 文件名时间快捷设置
- **WHEN** 用户选择的文件名中包含可识别的日期时间信息（通过 `FileNameDateParser` 解析）
- **THEN** MUST 在时间选择器下方显示快捷按钮，格式为"使用文件名时间: yyyy-MM-dd HH:mm"
- **THEN** 点击快捷按钮后 MUST 将开始时间设为解析出的时间，结束时间设为开始时间 + 1 小时
- **THEN** MUST NOT 自动覆盖用户当前选中的时间，仅作为辅助选项供用户主动点击

### Requirement: 文件选择器
iOS App 导入录音 sheet SHALL 支持通过系统文件选择器选择音视频文件。

#### Scenario: 选择音视频文件
- **WHEN** 用户点击"选择文件"按钮
- **THEN** MUST 弹出系统文件选择器（UIDocumentPickerViewController）
- **THEN** 文件类型过滤 MUST 包含：m4a、mp3、aac、wav、mp4 等音视频格式
- **THEN** 选择文件后 MUST 在 sheet 中显示文件名和文件大小
- **THEN** "导入"按钮 MUST 变为可用状态

#### Scenario: 取消文件选择
- **WHEN** 用户在文件选择器中点击取消
- **THEN** MUST 返回导入录音 sheet，保持之前的状态不变

### Requirement: 相册视频选择器
iOS App 导入录音 sheet SHALL 支持从相册选择视频文件。

#### Scenario: 选择相册视频
- **WHEN** 用户点击"从相册导入"按钮
- **THEN** MUST 弹出相册选择器（PhotosPicker），筛选视频类型
- **THEN** 首次使用时 MUST 请求相册访问权限
- **THEN** 选择视频后 MUST 在 sheet 中显示文件名和文件大小
- **THEN** "导入"按钮 MUST 变为可用状态

#### Scenario: 相册视频格式兼容
- **WHEN** 从相册加载视频文件
- **THEN** MUST 优先尝试以 `.movie` contentType 加载（`VideoTransferable`）
- **THEN** 如果 `.movie` 加载返回 nil，MUST fallback 尝试 `.mpeg4Movie` contentType（`MPEG4VideoTransferable`）
- **THEN** 如果两种方式均返回 nil，MUST 显示错误提示"无法加载所选视频，格式可能不支持"

#### Scenario: 相册权限被拒绝
- **WHEN** 用户拒绝相册访问权限
- **THEN** MUST 显示提示引导用户到系统设置中开启权限

### Requirement: 导入按钮行为
iOS App 导入录音 sheet SHALL 在用户点击导入按钮后触发音频处理流程。

#### Scenario: 点击导入按钮
- **WHEN** 用户已选择文件且点击"导入"按钮
- **THEN** MUST 显示进度指示器（"正在处理..."）
- **THEN** MUST 禁用所有交互控件，防止重复操作
- **THEN** MUST 调用音频导入处理服务开始转码和拆分

#### Scenario: 导入成功
- **WHEN** 音频处理完成
- **THEN** MUST 关闭 sheet
- **THEN** MUST 刷新时间线显示新导入的录音段

#### Scenario: 导入失败
- **WHEN** 音频处理失败（格式不支持、磁盘空间不足等）
- **THEN** MUST 隐藏进度指示器
- **THEN** MUST 显示错误提示（alert），说明失败原因
- **THEN** MUST 恢复交互控件，允许用户重试或取消
