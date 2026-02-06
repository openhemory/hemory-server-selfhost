## Why

当前 15 分钟 Azure 分段上传逻辑混乱，导致文件丢失、上传失败（如 File not found）、离线缓存排队策略不可靠，并影响主/子录音保存与拆分，需要尽快修复以保证录音与上传稳定性。

## What Changes

- 明确 15 分钟上传与录音拆分的边界，确保上传不影响主/子录音生成。
- 修复上传时的文件可用性与命名/路径一致性，避免 File not found。
- 调整离线缓存队列策略，确保网络恢复后可稳定重试上传。

## Capabilities

### New Capabilities
- `azure-segment-upload`: 15 分钟 Azure 分段上传的稳定性、缓存队列与错误恢复规则。

### Modified Capabilities

<!-- 无 -->

## Impact

影响 Watch 端 Azure 上传服务与录音生成流程（如 AzureBlobUploader、RecordingViewModel、离线缓存队列与同步日志）。
