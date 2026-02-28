# spec.local.iosapp.inf_share-extension

> 系统共享入口 — 注册 Document Types、响应外部 App 共享文件、自动跳转到对应导入页面

## Dependencies

- `spec.arch.iosapp`
- `spec.local.iosapp.ui_audio-import`
- `spec.local.iosapp.ui_subtitle-import`

## ADDED Requirements

### Requirement: Document Types 注册
iOS App SHALL 在 Info.plist 中注册支持的文件类型，使 Hemory 出现在系统"打开方式"和"共享"列表中。

#### Scenario: 音频文件类型注册
- **WHEN** 用户在其他 App 中对音频文件（m4a、mp3、aac、wav）选择"打开方式"或"共享"
- **THEN** Hemory MUST 出现在可选 App 列表中

#### Scenario: 视频文件类型注册
- **WHEN** 用户在其他 App 中对视频文件（mp4）选择"打开方式"或"共享"
- **THEN** Hemory MUST 出现在可选 App 列表中

#### Scenario: 文本文件类型注册
- **WHEN** 用户在其他 App 中对文本文件（srt、txt、md）选择"打开方式"或"共享"
- **THEN** Hemory MUST 出现在可选 App 列表中

### Requirement: 外部文件接收与路由
iOS App SHALL 在接收到外部共享文件时，根据文件类型自动跳转到对应的导入页面。

#### Scenario: 接收音视频文件
- **WHEN** 系统通过 URL 传递音视频文件到 Hemory
- **THEN** MUST 自动打开导入录音 sheet
- **THEN** MUST 自动填充已选文件信息（文件名、大小）
- **THEN** 开始时间 MUST 默认为当前时间取整到最近的整点或半点

#### Scenario: 接收文本文件
- **WHEN** 系统通过 URL 传递文本文件（srt/txt/md）到 Hemory
- **THEN** MUST 自动打开导入对话字幕 sheet
- **THEN** MUST 自动填充已选文件信息
- **THEN** 开始时间 MUST 默认为当前时间取整到最近的整点或半点

#### Scenario: App 未在前台
- **WHEN** Hemory 未在前台运行时接收到共享文件
- **THEN** MUST 启动 App 并自动跳转到对应导入页面
- **THEN** MUST 正确传递文件 URL

### Requirement: URL Scheme 扩展
iOS App SHALL 扩展现有 `himory://` URL scheme 支持导入操作。

#### Scenario: 导入录音 URL
- **WHEN** 收到 `himory://import-audio` URL
- **THEN** MUST 打开导入录音 sheet

#### Scenario: 导入字幕 URL
- **WHEN** 收到 `himory://import-subtitle` URL
- **THEN** MUST 打开导入对话字幕 sheet

#### Scenario: 未知 URL path
- **WHEN** 收到未识别的 `himory://` URL path
- **THEN** MUST 静默忽略，不显示错误
