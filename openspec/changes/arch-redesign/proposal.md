## Why

当前项目缺乏统一的技术架构约束文档，导致 agent 在实现时缺少明确的技术边界和规范指引。现有的 `arch_2.0.md` 偏向产品架构描述，缺少对技术栈、代码规范、分层约束、依赖管理等方面的强制性约束。需要建立正规化的基础技术架构约束，让 agent 在工作时有明确的技术边界。

## What Changes

- 新增各端点(endpoint)的技术架构约束文档，定义技术栈、分层规范、依赖约束
- 新增全局技术约束文档，定义跨端共享的技术原则和规范
- 将现有 `arch_2.0.md` 重构为产品架构概览，技术细节下沉到各端点约束文档
- **BREAKING**: 后续所有 spec 和实现必须遵循技术架构约束

## Capabilities

### New Capabilities

- `arch-global`: 全局技术架构约束 - 定义跨端共享的技术原则、命名规范、错误处理、日志规范、安全基线
- `arch-iosapp`: iOS App 技术架构约束 - Swift/SwiftUI 技术栈、Clean Architecture 分层、依赖注入、并发模型
- `arch-watchapp`: Watch App 技术架构约束 - WatchKit 技术栈、后台任务约束、资源限制、与 iOS 通信规范
- `arch-router`: Router 技术架构约束 - Python/FastAPI 技术栈、DDD 子域划分、API 设计规范、中间件约束
- `arch-worker`: Worker 技术架构约束 - Python 技术栈、处理流水线规范、模型推理约束、资源管理

### Modified Capabilities

(无现有 capability 需要修改，这是新增的架构约束层)

## Impact

- **文档结构**: 新增 `openspec/specs/arch/` 目录存放架构约束文档
- **开发流程**: agent 在实现任何 spec 前必须先检查对应端点的技术架构约束
- **代码审查**: 所有代码变更需符合技术架构约束
- **现有代码**: 不要求立即重构，但新代码必须遵循约束
