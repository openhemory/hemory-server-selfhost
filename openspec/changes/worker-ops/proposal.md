## Why

Worker 核心功能（转写 + 声纹）完成后，需要补齐运维能力：HTTP API（健康检查、指标监控、队列查询）、集成测试、性能测试、Docker 部署配置，确保 Worker 可稳定运行在生产环境。

## What Changes

- **Worker HTTP API**：实现 `/health`、`/metrics`、`/tasks/queue`、`/tasks/current`、`/tasks/{id}/retry` 端点
- **集成测试**：端到端测试（上传 → 拉取 → 处理 → 提交）、锁定冲突、心跳超时、失败重试
- **性能测试**：单任务耗时、GPU 利用率、内存峰值、并发吞吐量
- **部署配置**：Dockerfile（FFmpeg + CUDA + Python）、docker-compose.yml、启动脚本、配置示例

## Capabilities

无新增或修改 capability，本 change 聚焦于运维和质量保障。

## Impact

**新增代码**:
- `worker/src/hemory_worker/api.py`: 完整的 HTTP API 实现
- `worker/tests/integration/`: 集成测试
- `worker/tests/performance/`: 性能测试
- `worker/Dockerfile`: Docker 镜像构建
- `worker/.env.example`: 配置示例

**修改代码**:
- `docker-compose.yml`: 增加 Worker 服务定义

**前置依赖**: `worker-voiceprint` change 已完成（或至少 `worker-transcription` 已完成）
