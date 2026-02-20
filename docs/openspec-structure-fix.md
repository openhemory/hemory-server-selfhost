# OpenSpec 目录结构修复记录

## 问题描述

在之前的 change 归档过程中，delta spec 被同步到了错误的位置：

- ❌ `openspec/specs/inf_storage/spec.md` （顶层离散目录）
- ✅ 应该是 `openspec/specs/local/vault/inf_storage/spec.md`

类似的问题也出现在其他 change 中：
- `specs/ui_aura/spec.md` → 应该是 `specs/local/watchapp/ui_aura/spec.md`
- `specs/ui_main-upload-indicator/spec.md` → 应该是 `specs/local/watchapp/ui_main-upload-indicator/spec.md`

## 根本原因

`openspec/config.yaml` 中的目录结构规则不够明确，导致：
1. 创建 delta spec 时路径不规范
2. Sync 时没有验证目标路径的正确性
3. 允许在顶层创建离散的 spec 目录

## 修复措施

### 1. 清理错误的顶层目录

```bash
rm -rf openspec/specs/inf_storage
```

### 2. 更新 `openspec/config.yaml`

增强了目录结构规则，明确了：

#### 三种 Spec 类型及其路径

1. **Arch Spec（架构约束）**
   - 路径：`openspec/specs/arch/<endpoint>/spec.md`
   - 示例：`arch/watchapp/spec.md`

2. **Local Spec（单端改动）**
   - 路径：`openspec/specs/local/<endpoint>/<layer>_<capability>/spec.md`
   - 示例：`local/vault/inf_storage/spec.md`

3. **Domain Spec（跨端协作）**
   - 路径：`openspec/specs/domain/<domain>/<capability>/spec.md`
   - 示例：`domain/auth/apple-id-login/spec.md`

#### 禁止的路径模式

明确列出了错误的路径模式：
- ❌ `openspec/specs/<layer>_<capability>/spec.md`
- ❌ `openspec/specs/inf_storage/spec.md`
- ❌ `openspec/specs/ui_aura/spec.md`

#### 验证规则

在创建或同步 spec 时，必须验证：
1. 路径格式正确（符合三种类型之一）
2. endpoint 有效（iosapp, watchapp, router, worker, vault）
3. layer 有效（ui, app, dom, inf, int, ops）
4. domain 有效（transcription, sync, voiceprint, agent, auth）
5. 不存在顶层离散目录

## 当前状态

### 正确的目录结构

```
openspec/specs/
├── arch/
│   ├── global/
│   ├── iosapp/
│   ├── watchapp/
│   ├── router/
│   ├── worker/
│   └── vault/
├── local/
│   ├── iosapp/
│   ├── watchapp/
│   ├── router/
│   ├── worker/
│   └── vault/
│       └── inf_storage/  ← 正确位置
└── domain/
    ├── agent/
    ├── auth/
    ├── sync/
    ├── transcription/
    └── voiceprint/
```

### 验证

```bash
# 检查顶层是否有离散目录
find openspec/specs -maxdepth 1 -type d ! -name specs ! -name arch ! -name local ! -name domain

# 应该返回空（只有 arch, local, domain 三个顶层目录）
```

## 后续行动

1. **修复现有 change 中的 delta spec 路径**
   - 检查 `openspec/changes/watch-upload-indicator/specs/`
   - 将 `ui_aura/` 移动到 `local/watchapp/ui_aura/`
   - 将 `ui_main-upload-indicator/` 移动到 `local/watchapp/ui_main-upload-indicator/`

2. **更新 openspec CLI 工具**
   - 在创建 delta spec 时验证路径
   - 在 sync 时验证目标路径
   - 拒绝不符合规范的路径

3. **文档更新**
   - 在 `openspec/specs/index.md` 中强调目录结构规则
   - 在 change 创建指南中说明正确的 delta spec 路径

## 日期

2026-02-20
