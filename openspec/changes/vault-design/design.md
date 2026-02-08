## Context

Hemory 当前有 4 个端点，引入 vault 后各端点职责重新划分：

| 端点 | 之前 | 之后 |
|------|------|------|
| **iosapp** | 客户端，用户交互 | 不变 |
| **watchapp** | 客户端，录音采集 | 不变 |
| **router** | API 网关 + LLM 调用（摘要）+ 凭证分发 | **纯代理**：身份验证、API 代理、vault 寻址、Worker 分配 |
| **worker** | 计算引擎（转码+转写+声纹识别+SRT） | **纯计算**：转码→转写→SRT 输出，不管理任何用户数据 |
| **vault** | _(新增)_ | **数据服务**：用户核心数据全生命周期管理 |

**核心原则**：所有与用户数据相关的能力归入 vault。Worker 只做无状态计算，Router 只做请求代理。

### vault 承担的职责

| 职责 | 原归属 | 说明 |
|------|--------|------|
| 转写数据存储 | _(新增)_ | 接收 Worker 的 SRT 输出，持久化到文件系统 |
| 声纹档案管理 | Worker | 声纹注册、存储、检索、说话人识别 |
| 摘要生成 | Router | vault 自行调用 LLM 生成摘要 |
| 上下文维护 | _(新增)_ | hemory.md 的生成和维护 |

> **注意**：MCP 对外服务（MCP Server、Resources、Tools）将在独立 change 中规划。

### 核心设计理念（继承自 hemory-spec-v3.0）

**SRT 即数据库，序号即锚点**：
- SRT 文件是唯一数据源（Single Source of Truth）
- 文件系统是主存储，人类可读
- index.db（SQLite）仅作为查询加速索引，丢失可从文件系统重建

### 当前约束
- 技术栈统一使用 Python 3.11+
- 支持私有部署（Mac mini / Linux）和 SaaS 两种模式

## Goals / Non-Goals

**Goals:**
- 新增 vault 端点，作为用户核心数据的唯一归属地
- vault 承担声纹管理（从 Worker 移入）和摘要生成（从 Router 移入）
- 遵循 v3.0 信息架构：纯文件系统存储 + index.db 索引
- 通过 Storage Backend 抽象层预留 S3 等对象存储扩展能力

**Non-Goals:**
- 本 change 不修改 Router/Worker 的现有代码（职责收窄在后续 change 中执行）
- 不实现 MCP Server 和 MCP Resources/Tools（在独立 change 中规划）
- 不实现笔记/文档管理（第一阶段聚焦转写和沟通数据，预留扩展）
- 不实现声纹向量存储方案（在独立 change 中规划）
- 不实现 S3 存储后端（在独立 change 中规划）

## Decisions

### Decision 1: vault 作为独立端点，承担所有用户数据职责

**选择**: vault 是与 router、worker 平级的独立端点。所有与用户数据相关的能力（存储、声纹、摘要、上下文）全部归入 vault。

**理由**:
- 单一数据归属地，避免用户数据分散在多个端点
- Worker 回归纯计算，无状态，易于水平扩展
- Router 回归纯代理，无状态，易于水平扩展
- vault 作为有状态服务独立管理，数据一致性有保障

**替代方案**:
- 声纹留在 Worker → 用户数据分散，Worker 变成有状态服务
- 摘要留在 Router → Router 需要 LLM 依赖和数据存储，职责不纯

### Decision 2: 新的数据流——vault 主导后处理

**选择**: Worker 只产出原始 SRT，推送到 vault 后，vault 自行完成后续处理链。

**新数据流**:
```
iosapp → Router(代理) → Worker(转码+转写)
                              │
                         原始 SRT + 音频元数据
                              │
                              ▼
                           vault
                              │
                    ┌─────────┼─────────┐
                    ▼         ▼         ▼
              存储 SRT    声纹匹配   摘要生成
              + meta     (推理模型)   (LLM)
              + 索引         │         │
                    ▼         ▼         ▼
              conv.srt   speakers   summary.md
              meta.json    .json    hemory.md
```

**vault 内部处理链**:
```
/ingest/transcription 收到 SRT
  → 1. 写入 conv.srt + meta.json（立即完成）
  → 2. 解析 SRT 生成初始 speakers.json
  → 3. 更新 index.db
  → 4. 异步触发声纹匹配（更新 speakers.json）
  → 5. 异步触发摘要生成（写入 summary.md）
  → 6. 异步触发上下文生成（写入 hemory.md）
```

**理由**:
- vault 拥有所有数据，可以自主编排后处理流程
- Worker 只需关心"把音频转成 SRT"这一件事
- 后处理步骤（声纹、摘要、上下文）可以异步执行，不阻塞摄入

### Decision 3: 多用户 + 功能域目录结构

**选择**: vault 根目录下按 `{user_id}`（hash 唯一编码）隔离用户数据，每个用户目录下按功能域组织子目录。

**vault 文件系统结构**:
```
~/.hemory/vault/
└── {user_id}/                            # 用户隔离层（hash 唯一编码）
    ├── hemory.md                         # 全局用户上下文
    ├── index.db                          # 该用户的 SQLite 索引（可重建）
    │
    ├── conversations/                    # 功能域：会话转写
    │   └── YYYYMM/                       # 按月份分目录
    │       └── conv_YYYYMMDD_HHmmss/     # 会话目录
    │           ├── meta.json
    │           ├── conv.srt              # 主数据
    │           ├── speakers.json
    │           ├── hemory.md             # 会话级上下文
    │           ├── summary.md
    │           └── agents/
    │
    ├── voiceprints/                      # 功能域：声纹档案
    │   ├── registry.json                 # 声纹注册表（底层向量存储方案独立规划）
    │   └── ...                           # 向量存储文件（由后续 change 决定）
    │
    ├── notes/                            # 功能域：笔记（预留）
    │
    └── documents/                        # 功能域：文档（预留）
```

**多用户设计要点**:
- `user_id` 为 hash 唯一编码（如 SHA-256 前 16 位），不暴露用户真实身份
- 每个用户拥有独立的 index.db，用户间数据完全隔离
- 私有部署模式下通常只有一个 user_id
- SaaS 模式下通过 user_id 实现多租户隔离
- 摄入 API 请求需携带 user_id，vault 据此定位用户数据目录

**功能域扩展设计**:
- `conversations/` — 会话转写数据（第一阶段实现）
- `voiceprints/` — 声纹档案（第一阶段实现）
- `notes/` — 用户笔记（预留，未来扩展）
- `documents/` — 用户文档（预留，未来扩展）
- 新增功能域只需在用户目录下创建新子目录，不影响已有数据

**index.db 索引内容**（每用户一个）:
```
conversations 表    — 会话索引（id, path, recorded_at, duration_ms, status）
utterances 表       — Utterance 索引（conv_id, seq, start_ms, end_ms, speaker_label, text）
utterances_fts 表   — FTS5 全文搜索虚拟表
speakers 表         — 说话人全局索引（voiceprint_id, name, first_seen, last_seen）
```

### Decision 4: 存储后端抽象 + 本地文件系统优先

**选择**: vault 的文件读写通过 Storage Backend 抽象层进行，第一阶段只实现本地文件系统后端（LocalStorageBackend），预留 S3 等对象存储后端的扩展能力。

**Storage Backend 接口**:
```
read(path) → bytes
write(path, data) → void
exists(path) → bool
list(prefix) → [path]
delete(path) → void
```

**架构分层**:
```
dom_core-data / app_ingest
              │
        Storage Backend（抽象层）
         ┌────┴────┐
    LocalFS      S3（未来）
    Backend      Backend
```

**核心原则**:
- **SRT 即真相**：`conv.srt` 是唯一数据源，无论存储在本地还是 S3
- **人类可读**：本地模式下可直接用文本编辑器访问
- **索引可重建**：index.db 丢失可从 Storage Backend 完全重建

**index.db 的特殊处理**:
- index.db（SQLite）始终存储在本地（不放入 Storage Backend）
- 本地模式：index.db 在用户数据目录内
- S3 模式（未来）：index.db 在本地缓存目录，从 S3 文件重建

**理由**:
- 抽象层使存储后端可替换，不影响上层业务逻辑
- 第一阶段聚焦本地文件系统，S3 后端在独立 change 中实现
- 多用户隔离通过 key prefix（`{user_id}/...`）天然兼容本地和 S3

### Decision 5: 声纹管理归入 vault

**选择**: vault 管理声纹档案库（`voiceprints/` 目录），负责声纹注册、检索和说话人识别。

**声纹处理流程**:
1. vault 收到新会话的 SRT 后，提取音频片段
2. 使用推理模型提取声纹向量
3. 与已有声纹比对
4. 匹配成功 → 更新 speakers.json 中的 name 和 voiceprint_id
5. 未匹配 → 注册为新声纹，等待用户命名

**理由**:
- 声纹是用户数据，归属 vault 符合"单一数据归属地"原则
- vault 拥有所有历史声纹，跨会话匹配更准确
- Worker 不再需要加载声纹模型，资源消耗降低

### Decision 6: 摘要生成归入 vault

**选择**: vault 自行调用 LLM（通过 OpenRouter 或本地模型）生成会话摘要。

**摘要生成流程**:
1. vault 收到新会话的 SRT 后，异步触发摘要生成
2. 读取 conv.srt + speakers.json（含姓名映射）+ 全局 hemory.md
3. 调用 LLM 生成摘要
4. 写入 summary.md

**理由**:
- vault 拥有完整上下文（SRT + 声纹 + 历史上下文），生成的摘要质量更高
- Router 不再需要 LLM 依赖，回归纯代理
- 摘要生成可以在声纹匹配完成后执行，使用真实姓名而非 spk_NN

### Decision 7: 索引重建机制

**选择**: vault 提供 `rebuild-index` 命令，通过 Storage Backend 扫描文件重建 index.db。

## Risks / Trade-offs

| Risk | Mitigation |
|------|------------|
| vault 承担过多职责（存储+声纹+摘要） | 内部模块化设计，各能力独立可测试；未来可拆分微服务 |
| vault 需要加载声纹模型，资源消耗增加 | 私有部署下 vault 独占 GPU/CPU 资源；声纹匹配异步执行 |
| vault 需要 LLM 访问能力（摘要生成） | 通过 OpenRouter API 调用，无需本地部署 LLM |
| 文件系统操作非原子性 | 先写文件再更新索引；索引不一致时可重建 |
| 后处理链（声纹→摘要→上下文）任一步骤失败 | 各步骤独立，失败不影响已完成步骤；支持重试 |
| Storage Backend 抽象层增加复杂度 | 第一阶段只实现 LocalFS，接口简单；抽象层薄 |

## Open Questions

1. **音频文件管理**: vault 做声纹匹配需要音频片段。audio.m4a 是复制到 vault 还是引用原始路径？
2. **LLM 调用方式**: 摘要生成调用 OpenRouter API 还是本地模型？私有部署和 SaaS 模式是否不同？
3. **Worker 的声纹预处理**: Worker 是否仍做 VAD 切割（为声纹匹配准备音频片段），还是 vault 自己做？
