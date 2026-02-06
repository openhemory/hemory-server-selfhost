## Why

当前 15 分钟 Azure 上传逻辑会影响子文件的生成与拆分，导致主/子录音结构与 55 分钟切分规则不一致，需要尽快修复以保证录音结构稳定与展示一致性。

## What Changes

- 确保 15 分钟 Azure 上传不干扰 55 分钟子录音拆分与主/子文件生成。
- 子录音生成与上传解耦，上传失败/重试不影响子文件命名与拆分节奏。
- 列表与详情页展示继续基于实际主/子录音结构聚合与切换。

## Capabilities

### New Capabilities
- `recording-display-logic`: 录音列表与详情页对主/子录音聚合、切分与播放的显示规则，并确保上传逻辑不影响拆分。

### Modified Capabilities

<!-- 无 -->

## Impact

影响 Watch 端录音/上传逻辑与列表/详情显示（如 RecordingViewModel、AzureBlobUploader、列表/详情视图与录音数据聚合）。
