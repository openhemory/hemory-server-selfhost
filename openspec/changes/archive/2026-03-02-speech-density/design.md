## Context

当前时间线视图已有多层叠加数据（心率折线、步数柱状、睡眠区间、日程事件），均通过 ZStack 分层渲染。全日 SRT 已通过 `GET /timeline/{date}/srt` 生成并持久化到 `{user_id}/timeline/{YYYY}/{MMDD}.srt`。

说话密度需要从全日 SRT 中提取每个时间段的字数，按固定窗口聚合后归一化，作为新的叠加数据层供 iOS 客户端展示。

## Goals / Non-Goals

**Goals:**
- 提供 API 从全日 SRT 计算并返回说话密度数据
- 密度数据持久化到磁盘，支持缓存（SRT 未变化时直接返回）
- iOS 端以柱状条叠加在时间轴上，与现有叠加层风格一致

**Non-Goals:**
- 不做实时密度计算（必须先有全日 SRT）
- 不区分说话人的密度（仅总体密度，不按 speaker 拆分）
- 不做 Watch App 端展示

## Decisions

### 1. 桶粒度：5 分钟

**选择**：每 5 分钟一个聚合桶，一天最多 288 个桶。

**理由**：
- 1 分钟粒度（1440 桶）数据量大，且在 `hourHeight=48px` 下每分钟仅 0.8px，视觉上无法区分相邻桶
- 10 分钟粒度过粗，无法反映对话节奏变化
- 5 分钟 = 4px 高度（5 × 0.8），是可区分的最小视觉单元，且与步数叠加的"每小时"粒度互补

**替代方案**：动态粒度（按录音覆盖密度自适应）— 复杂度高，客户端渲染逻辑难统一，放弃。

### 2. 字数统计方式

**选择**：CJK 字符逐字计数 + 非 CJK 文本按空格分词计数，去除标点和空白。

```python
import re, unicodedata

def count_effective_chars(text: str) -> int:
    clean = re.sub(r'[\s\p{P}]+', ' ', text, flags=re.UNICODE).strip()
    count = 0
    for ch in clean:
        if unicodedata.category(ch).startswith('Lo'):
            count += 1  # CJK 等表意文字
        elif ch == ' ':
            count += 1  # 空格分隔 = 一个英文单词边界
    # 末尾如果没有空格，最后一个英文单词也要算
    if clean and not unicodedata.category(clean[-1]).startswith('Lo') and clean[-1] != ' ':
        count += 1
    return count
```

**理由**：用户录音以中文为主，CJK 逐字计数最直观。英文按单词计数避免字母级膨胀。

### 3. 归一化方式

**选择**：全日最大桶值归一化（`density = char_count / max_char_count`）。

**理由**：
- 简单，客户端无需知道绝对字数含义
- 每天独立归一化，不同天的密度视觉可比（都是"当天最活跃时段"为满格）
- 客户端收到 `0.0~1.0` 直接乘以可用宽度即可

**替代方案**：固定阈值归一化（如每 5 分钟 200 字为满格）— 需要调参，且不同用户说话速度差异大，放弃。

### 4. 持久化与缓存策略

**文件**：`{user_id}/timeline/{YYYY}/{MMDD}.density.json`

**缓存判断**：API 请求时检查 timeline JSON 的 `srt_generated_at` 和 `density_generated_at`：
- 若 `density_generated_at >= srt_generated_at` 且 `.density.json` 存在 → 直接返回缓存
- 否则 → 从 `.srt` 重新计算并写入

这样当全日 SRT 重新生成后，密度数据会自动失效并重新计算。

### 5. API 响应格式

```json
{
  "date": "2026-03-02",
  "bucket_size_minutes": 5,
  "max_char_count": 342,
  "buckets": [
    {"minute": 480, "char_count": 120, "density": 0.35},
    {"minute": 485, "char_count": 342, "density": 1.0}
  ]
}
```

只返回 `char_count > 0` 的桶，空桶省略。`minute` 为当天 00:00 起的分钟偏移量。

### 6. iOS 叠加层设计

**视图**：`SpeechDensityOverlayView`，与 `StepCountOverlayView` 同构。

**参数**：`buckets: [SpeechDensityBucket]`、`hourHeight`、`leadingOffset`。

**渲染**：每个桶画一个 `RoundedRectangle`：
- Y 偏移 = `bucket.minute / 60.0 * hourHeight`
- 高度 = `5.0 / 60.0 * hourHeight`（固定 5 分钟 = 4px）
- 宽度 = `density * availableWidth`
- 颜色 = `Color.orange.opacity(0.4)`（与心率红、步数绿、日程蓝区分）

**Toggle**：`HealthLayerToggleView` 新增 `showSpeechDensity` 参数（icon: `text.bubble.fill`，label: `语密`，color: `.orange`）。此 toggle 独立于 HealthKit 权限判断，始终显示。

### 7. 数据加载时机

`TimelineViewModel.loadTimeline()` 完成后，若 timeline 有 `srt_generated_at`，异步请求 `/timeline/{date}/speech-density`。失败不影响主时间线展示。

## Risks / Trade-offs

- **[SRT 未生成时无数据]** → API 返回 404，客户端隐藏叠加层，不影响体验
- **[计算开销]** → 全日 SRT 通常 < 1MB，解析 + 聚合在毫秒级完成，可接受
- **[跨午夜录音]** → SRT 已在 `get_day_srt` 中处理了绝对时间偏移，密度计算直接使用 SRT 中的时间戳，天然正确
- **[密度文件与 SRT 不同步]** → 通过 `srt_generated_at` vs `density_generated_at` 时间戳比较自动失效，无需手动清理
