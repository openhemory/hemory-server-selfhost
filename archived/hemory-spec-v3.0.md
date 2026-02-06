# Hemory 信息架构规格说明书 v3.0

**版本**: 3.0
**日期**: 2026-01-13
**状态**: 设计草案
**核心理念**: SRT 即数据库，序号即锚点

---

## 1. 设计理念

### 1.1 核心思想

**SRT 文件本身就是结构化数据**，无需转换为其他格式：

```
conv.srt  ←  主数据文件（人类可读）
   │
   ├── #1   → 第1条发言（Utterance）
   ├── #2   → 第2条发言
   ├── #3   → 第3条发言
   └── ...
```

类比 HTML：
- `conv.srt` ≈ `index.html`（主文档）
- `conv.srt#42` ≈ `index.html#section-42`（锚点引用）

描述srt的meta信息，
类似md前面 yml 的信息部分。



### 1.2 设计原则

| 原则 | 说明 |
|------|------|
| **SRT 即真相** | SRT 文件是唯一数据源，其他文件都是索引/视图 |
| **序号即 ID** | SRT 中的序号就是 Utterance 的唯一标识 |
| **人类可读** | 用任何文本编辑器都能直接阅读和编辑 |
| **索引可重建** | 索引文件丢失可从 SRT 重新生成 |

---

## 2. SRT 作为主数据格式

### 2.1 标准 SRT 结构

```srt
1
00:00:15,000 --> 00:00:23,500
[spk_01] 好的，大家都能听到吗？我们开始今天的V2.0需求评审。

2
00:00:24,000 --> 00:00:28,000
[spk_02] 没问题，屏幕我已经共享了。

3
00:00:30,000 --> 00:00:35,000
[spk_01] 首先是自动导入功能。

4
00:00:38,000 --> 00:00:45,000
[spk_03] 技术上我们可以做后台处理。
```

**说话人标记格式**: `[spk_NN]`

- SRT 中**始终保持原始标签**: `[spk_01]`、`[spk_02]`
- 真实姓名通过 `speakers.json` 映射表关联
- 无说话人标记: 兼容，整行即为文本内容

### 2.2 Utterance 定义

**一个 SRT 条目 = 一个 Utterance**

```
┌─────────────────────────────────────────┐
│  42                          ← 序号 (Utterance ID)
│  00:05:30,000 --> 00:05:45,200   ← 时间戳
│  [spk_01] 这个方案我觉得可行。   ← 说话人标签 + 文本
└─────────────────────────────────────────┘
```

字段提取：
- **id**: `42`（序号）
- **start**: `00:05:30,000` → `330000ms`
- **end**: `00:05:45,200` → `345200ms`
- **speaker_label**: `spk_01`（从 `[...]` 提取）
- **speaker_name**: `张三`（从 `speakers.json` 映射）
- **text**: `这个方案我觉得可行。`

建议： 重新生成srt，或合并、拆分会话时候，序号会发生变化。导致后续引用数据都失效。
重新生成srt后，后续一串全部失效。


### 2.3 URI 定位方案

**格式**: `conv_YYYYMMDD_HHmmss[_NN]#序号`

```
conv_20251203_140000#12
│                    │
│                    └── Utterance 序号（SRT 中的第12条）
└── 会话 ID
```

**路径解析规则**:

| URI | 解析步骤 | 最终路径 |
|-----|----------|----------|
| `conv_20251203_140000#12` | 提取月份 `202512` | `conversations/202512/conv_20251203_140000/conv.srt` → 第12条 |
| `conv_20251203_140000_01#5` | 提取月份 `202512` | `conversations/202512/conv_20251203_140000_01/conv.srt` → 第5条 |

**解析代码**:

```swift
struct UtteranceURI {
    let conversationId: String   // conv_20251203_140000
    let utteranceIndex: Int      // 12

    /// 解析 URI 字符串
    static func parse(_ uri: String) -> UtteranceURI? {
        let parts = uri.split(separator: "#")
        guard parts.count == 2,
              let index = Int(parts[1]) else { return nil }
        return UtteranceURI(conversationId: String(parts[0]), utteranceIndex: index)
    }

    /// 获取月份目录 (从会话ID提取 YYYYMM)
    var monthDir: String {
        // conv_20251203_140000 → 202512
        let dateStart = conversationId.index(conversationId.startIndex, offsetBy: 5)
        let dateEnd = conversationId.index(dateStart, offsetBy: 6)
        return String(conversationId[dateStart..<dateEnd])
    }

    /// 获取 SRT 文件完整路径
    var srtPath: String {
        "conversations/\(monthDir)/\(conversationId)/conv.srt"
    }
}

// 使用示例
let uri = UtteranceURI.parse("conv_20251203_140000#12")!
// uri.srtPath → "conversations/202512/conv_20251203_140000/conv.srt"
// uri.utteranceIndex → 12
```

**扩展语法**:

大模型处理时，引用位置时使用。

| 语法 | 含义 |
|------|------|
| `conv_xxx#12` | 第12条 Utterance |
| `conv_xxx` | 整个会话（不带锚点） |

---

## 3. 文件系统结构

### 3.1 会话目录（极简）

```
~/Documents/Hemory/
├── hemory.md                             # 全局用户上下文
│
└── conversations/
    └── 202512/                           # 按月份分目录 (YYYYMM)
        ├── conv_20251203_140000/         # 会话ID = 目录名
        │   ├── meta.json
        │   ├── audio.m4a  #可能是多个子音频。不应该复制多份。应该指向唯一的原始文件。raw不变。
        │   ├── conv.srt  #55分钟一个srt，多段srt的识别，有可能spk_01 对应不同的。  conv.srt里有指向原始音频等的信息。
        │   ├── speakers.json #要考虑多段srt合并后的问题。    提供speaker-srt_spk_n 的er图。  重新确认存什么
        │   ├── hemory.md                 # 会话级上下文
        │   ├── summary.md
        │   │
        │   └── agents/                   # 🆕 Agent 生成结果
        │       ├── story_001.json
        │       ├── story_001.md
        │       ├── story_001.html
        │       ├── story_001_cover.png
        │       ├── illustrator_001.json
        │       ├── illustrator_001.png
        │       └── summary_001.md
        │
        └── conv_20251230_093000/
            └── ...
```

### 3.2 目录命名规则

**会话 ID 格式**: `conv_YYYYMMDD_HHmmss[_NN]`

| 部分 | 说明 | 示例 |
|------|------|------|
| `conv_` | 固定前缀 | `conv_` |
| `YYYYMMDD` | 日期 | `20251203` |
| `HHmmss` | 时间（24小时制） | `140000` |
| `_NN` | 可选后缀，同一秒内有多个会话时递增 | `_01`, `_02` |

**示例**:
- `conv_20251203_140000` — 2025年12月3日 14:00:00 的会话
- `conv_20251203_140000_01` — 同一秒的第2个会话
- `conv_20251203_140000_02` — 同一秒的第3个会话

### 3.3 文件职责

| 文件 | 职责 | 可重建 |
|------|------|--------|
| `conv.srt` | **主数据**：所有转录内容 | ❌ 不可重建 |
| `meta.json` | 会话元信息 | ❌ 不可重建 |
| `audio.m4a` | 原始音频 | ❌ 不可重建 |
| `speakers.json` | 说话人映射表 | ✅ 从 SRT + 声纹重建 |
| `hemory.md` | 会话级上下文 | ⚡ 动态生成 + 手工维护 |
| `summary.md` | AI 摘要 | ✅ 可重新生成 |
| `agents/*` | Agent 生成结果 | ✅ 可重新生成 |

### 3.4 Agent 生成结果命名规范

**文件命名格式**: `{agent_name}_{sequence}[_{variant}].{ext}`

| 组成部分 | 说明 | 示例 |
|----------|------|------|
| `agent_name` | Agent 名称 | `story`, `illustrator`, `summary` |
| `sequence` | 版本序号（多次生成递增） | `001`, `002`, `003` |
| `variant` | 可选：同版本的附属文件 | `cover`, `scene1`, `scene2` |
| `ext` | 文件扩展名 | `md`, `html`, `png`, `jpg` |

**示例**:
```
agents/
├── story_001.md             # 故事 v1
├── story_001.html           # 故事 v1 (HTML)
├── story_001_cover.png      # 故事 v1 封面
├── story_001_scene1.png     # 故事 v1 场景1
├── story_002.md             # 故事 v2（重新生成）
├── story_002.html
├── story_002_cover.png
├── illustrator_001.png      # 插图 v1
├── illustrator_002.png      # 插图 v2（重新生成）
├── summary_001.md           # 摘要 v1
└── summary_002.md           # 摘要 v2（重新生成）
```

**多版本策略**：
- 每次重新生成，`sequence` 递增（001 → 002 → 003）
- 保留历史版本，用户可对比或回退
- 最新版本 = 最大序号

**支持的 Agent 类型**:

| Agent | 输出格式 | 说明 |
|-------|----------|------|
| `story` | MD + HTML + PNG | 故事生成（含插图） |
| `illustrator` | PNG/JPG | 场景插图生成 |
| `summary` | MD | 会议摘要 |
| `mindmap` | MD + HTML | 思维导图 |
| `action_items` | MD | 待办事项提取 |
| `transcript_polish` | MD | 转录文本润色 |

---

## 4. 上下文文件 (hemory.md)

### 4.1 两级上下文

```
~/Documents/Hemory/
├── hemory.md                    # 全局上下文（用户级）
│
└── conversations/
    └── 202512/
        └── conv_xxx/
            └── hemory.md        # 会话上下文（会话级）
```

| 层级 | 文件位置 | 作用域 | 内容 |
|------|----------|--------|------|
| **全局** | `~/Documents/Hemory/hemory.md` | 所有会话 | 用户事实、常用术语、人物关系 |
| **会话** | `conv_xxx/hemory.md` | 单个会话 | 本次会话的特定上下文 |

### 4.2 全局 hemory.md（用户级）

用户的「事实 Prompt」，适用于所有会话：

```markdown
# 用户上下文

## 身份
- 我是产品经理，负责 Hemory 项目
- 公司：ABC科技

## 常用人物
- 张三：技术负责人，声纹ID vp_001
- 李四：设计师，声纹ID vp_002
- 王五：后端开发

## 术语修正
- "海默瑞" → "Hemory"
- "艾派" → "API"
- "优埃" → "UI"

## 项目背景
- Hemory 是一个智能音频管理系统
- 当前版本 v3.0
```

### 4.3 会话 hemory.md（会话级）

特定会话的上下文，动态生成 + 可手工编辑：

```markdown
# 会话上下文

## 说话人识别
- spk_01 = 张三（已通过声纹确认）
- spk_02 = 李四（已通过声纹确认）
- spk_03 = 未知（疑似新同事）

## 本次会议
- 主题：V2.0 需求评审
- 日期：2025-12-30 14:00

## 术语修正（本次会话）
- "无感化" → "无感化导入"（产品功能名）
- "DI" → "Dynamic Island"

## 上下文备注
- 讨论的「方案A」指的是后台静默处理
- 提到的「上次会议」是指 conv_20251225_100000
```

### 4.4 上下文优先级

当 AI 处理会话时，上下文合并顺序：

```
全局 hemory.md（基础）
       ↓
会话 hemory.md（覆盖/补充）
       ↓
最终上下文
```

**冲突处理**：会话级优先于全局级

### 4.5 生成与维护

| 来源 | 说明 |
|------|------|
| **自动生成** | 声纹匹配结果、转录修正建议 |
| **AI 推断** | 从对话内容提取的术语、人物关系 |
| **用户编辑** | 手工添加的备注、修正 |

```
转录完成 → AI 分析 → 生成初始 hemory.md → 用户可编辑
```

---

## 5. 元数据文件

### 5.1 meta.json

```json
{
  "version": "3.0",
  "id": "conv_20251230_140000",
  "created_at": "2025-12-30T14:00:00+08:00",

  "audio": {
    "file": "audio.m4a",
    "duration_ms": 3600000
  },

  "srt": {
    "file": "conv.srt",
    "utterance_count": 156,
    "language": "zh-CN"
  },

  "schedule": {
    "title": "项目周会",
    "attendees": ["张三", "李四", "王五"]
  },

  "topics": ["会议", "项目A"]
}
```

### 4.2 speakers.json（说话人映射表）

从 SRT 解析 + 声纹匹配后生成的映射表：

```json
{
  "version": "3.0",
  "conversation_id": "conv_20251230_140000",
  "generated_at": "2025-12-30T15:30:00+08:00",

  "speakers": {
    "spk_01": {
      "name": "张三",
      "voiceprint_id": "vp_001",
      "utterances": [1, 3, 7, 12, 15, 23, 45],
      "total_count": 45,
      "total_duration_ms": 890000
    },
    "spk_02": {
      "name": "李四",
      "voiceprint_id": "vp_002",
      "utterances": [2, 5, 9, 14, 18],
      "total_count": 38,
      "total_duration_ms": 720000
    },
    "spk_03": {
      "name": null,
      "voiceprint_id": null,
      "utterances": [4, 6, 8, 10],
      "total_count": 73,
      "total_duration_ms": 1990000
    }
  },

  "statistics": {
    "total_utterances": 156,
    "total_duration_ms": 3600000,
    "identified_speakers": 2,
    "unidentified_speakers": 1
  }
}
```

**设计要点**：
- SRT 中保持原始标签 `spk_01`、`spk_02`，**不修改**
- `speakers.json` 提供 `spk_XX` → 真实姓名的映射
- `name: null` 表示未识别的说话人
- `voiceprint_id` 关联声纹库中的档案
- `utterances` 数组存储该说话人的所有 SRT 序号

---

## 5. 数据流

### 5.1 转录完成后

```
Azure Speech 返回 SRT
        │
        ▼
   保存为 conv.srt
        │
        ▼
   解析 SRT 生成 speakers.json
        │
        ▼
   更新 meta.json（utterance_count 等）
```

### 5.2 声纹匹配后

```
对 conv.srt 中的 spk_01, spk_02 进行声纹匹配
        │
        ▼
   更新 speakers.json 中的映射
   spk_01 → name: "张三", voiceprint_id: "vp_001"
   spk_02 → name: "李四", voiceprint_id: "vp_002"
        │
        ▼
   SRT 文件保持不变（原始标签）
```

**注意**：声纹匹配结果写入 `speakers.json`，SRT 保持原始标签不变。

---

## 6. 查询示例

### 6.1 按说话人查询

```swift
// 获取「张三」的所有发言
let utteranceIds = speakers["张三"].utterances  // [1, 3, 7, 12, ...]
let utterances = utteranceIds.map { srt.getUtterance($0) }
```

### 6.2 按时间范围查询

```swift
// 获取 5:00 - 10:00 之间的发言
let utterances = srt.getUtterances(from: 300000, to: 600000)
```

### 6.3 关键词搜索

```swift
// 搜索包含「方案」的发言
let results = srt.search("方案")
// 返回: [(id: 42, text: "这个方案我觉得可行。"), ...]
```

---

## 7. SRT 解析器

### 7.1 Swift 实现

```swift
struct Utterance {
    let id: Int              // SRT 序号
    let startMs: Int
    let endMs: Int
    let speaker: String
    let text: String
}

class SRTParser {
    /// 解析整个 SRT 文件
    func parse(_ content: String) -> [Utterance]

    /// 获取指定序号的 Utterance
    func getUtterance(_ id: Int) -> Utterance?

    /// 按时间范围查询
    func getUtterances(from startMs: Int, to endMs: Int) -> [Utterance]

    /// 按说话人查询
    func getUtterances(bySpeaker name: String) -> [Utterance]

    /// 全文搜索
    func search(_ keyword: String) -> [Utterance]
}
```

### 7.2 索引重建

```swift
class SpeakersIndexBuilder {
    /// 从 SRT 重建 speakers.json
    func rebuild(from srtFile: URL) -> SpeakersIndex {
        let utterances = SRTParser().parse(srtFile)
        var speakers: [String: SpeakerInfo] = [:]

        for utt in utterances {
            if speakers[utt.speaker] == nil {
                speakers[utt.speaker] = SpeakerInfo()
            }
            speakers[utt.speaker]!.utterances.append(utt.id)
            speakers[utt.speaker]!.totalDurationMs += (utt.endMs - utt.startMs)
        }

        return SpeakersIndex(speakers: speakers)
    }
}
```

---

## 8. 与 v2.0 的差异

| 方面 | v2.0 | v3.0 |
|------|------|------|
| **主数据** | transcript/full.srt + full.json | conv.srt（单文件） |
| **Utterance ID** | 自定义 UUID | SRT 序号 |
| **说话人信息** | speakers.json 独立存储 | 内嵌在 SRT `<v>` 标签 |
| **索引** | 无 | speakers.json（可重建） |
| **引用方式** | 无 | `conv.srt#42` |

---

## 9. 设计优势

1. **极简**：核心只有一个 SRT 文件
2. **人类可读**：任何文本编辑器都能打开
3. **标准格式**：兼容所有字幕播放器
4. **可恢复**：索引丢失可重建
5. **版本控制友好**：纯文本，Git diff 清晰

---

## 10. 附录

### 10.1 SRT 时间格式转换

```swift
// SRT 时间 → 毫秒
func srtTimeToMs(_ time: String) -> Int {
    // "00:05:30,500" → 330500
    let parts = time.split(separator: ":")
    let secParts = parts[2].split(separator: ",")

    let hours = Int(parts[0])! * 3600000
    let minutes = Int(parts[1])! * 60000
    let seconds = Int(secParts[0])! * 1000
    let millis = Int(secParts[1])!

    return hours + minutes + seconds + millis
}

// 毫秒 → SRT 时间
func msToSrtTime(_ ms: Int) -> String {
    let hours = ms / 3600000
    let minutes = (ms % 3600000) / 60000
    let seconds = (ms % 60000) / 1000
    let millis = ms % 1000
    return String(format: "%02d:%02d:%02d,%03d", hours, minutes, seconds, millis)
}
```

### 10.2 说话人标签格式

```
标准格式:  [说话人名称] 文本内容
示例:      [张三] 这是张三说的话。
未识别:    [spk_01] 未匹配声纹的发言。
无标记:    直接是文本内容（兼容无说话人的SRT）
```

**解析正则**:
```swift
// 匹配 [speaker] 格式
let pattern = #"^\[([^\]]+)\]\s*(.*)$"#
// 组1: 说话人名称
// 组2: 文本内容
```

---

**文档版本**: v3.0
**最后更新**: 2026-01-13
**状态**: 设计草案



总反馈：
- 缺原始数据的描述
缺实体关系 ER
