# 需要做的：

## 所有会话和录音文件都保持严格时间戳

和标准的日程协议兼容
 - 可导入日程
   - 苹果ical
   - google ical
   - outlook ical
 - 可提供日程关联
 
1.	外部日历 → 你的系统：单向同步（只读导入，不在你这边改导入事件）
2.	你系统的“会话日程” → 其它日历工具：可被订阅/导入

下面给你一套最省事、兼容 Apple/Google 的规格组合，以及按你需求裁剪后的接口/实现清单。

⸻

一、你需要支持的两条“协议线”

1) 外部日历导入（只读）

优先建议支持这三种入口（从易到难）：

A. iCalendar 文件导入（.ics，一次性快照）
	•	解析 iCalendar（RFC 5545）里的 VCALENDAR/VEVENT/VTIMEZONE/VALARM/RRULE 等。  ￼

B. iCalendar 订阅（给你一个 .ics URL，你定时拉取）
	•	仍然是 RFC 5545 数据格式；你做 HTTP 拉取 + 增量对比（按 UID/RECURRENCE-ID/SEQUENCE 等）。  ￼

C. CalDAV 只读同步（适配 iCloud、以及 Google 的 CalDAV 接口）
	•	CalDAV（RFC 4791）基于 WebDAV，事件内容仍是 iCalendar（RFC 5545）。  ￼
	•	建议实现 WebDAV collection sync（RFC 6578）做高效增量同步。  ￼
	•	Google 的 CalDAV 访问必须 HTTPS + OAuth2，用 Basic Auth 会直接 401。  ￼

备注：iCloud 的“官方开发者级 API”不如 Google 明确，现实里第三方接 iCloud 日历通常就是走 CalDAV + Apple 的 App 专用密码（用户在 Apple 账户里生成）。  ￼

⸻

2) 你系统的“会话日程”对外发布（让别的日历工具引入）

为了 Apple/Google 都好用，最通用的是：

A. 提供可订阅的 iCalendar Feed（一个 https/webcal 的 .ics URL）
	•	用户在 Apple 端可以直接“添加订阅日历”并选 iCloud 同步到全设备。  ￼
	•	Google 端也能“从 URL 添加日历”，但刷新频率通常不是实时（常见是每天/一天几次，且不可强制立即刷新）。这一点别承诺 SLA。  ￼

B.（可选）提供 CalDAV Server
	•	如果你希望外部工具“像连账户一样”更可靠地同步你这套会话日程，才上 CalDAV；否则单一个 .ics 订阅 URL 往往就够了。  ￼

⸻

二、按你需求裁剪后的“最小实现清单”

A) 你系统内部的数据模型建议

把事件分两类存：
	1.	External（导入只读）
	•	source_id（来源：Google/CalDAV/ICS URL/文件）
	•	external_uid（iCal UID）
	•	external_recurrence_id（例外实例）
	•	raw_ics（原始内容可选，用于兼容“你没实现但要保真”的字段）
	•	normalized_fields（你要展示/搜索的标准字段：start/end/title/location/attendees…）
	•	etag / sync_token / last_seen_at（同步用）

	2.	Owned（你维护的会话日程）
	•	你可以自由编辑
	•	对外发布时生成 iCalendar（同样要稳定 UID）

关键点：外部导入事件在你系统里不允许改“源字段”；你如果要支持“标记/备注/隐藏”等体验，建议做一层 overlay（不回写源）。
⸻

B) 外部导入的同步策略（只读）

如果是 CalDAV：
	•	发现（principal / calendar-home-set）→ 列出 calendar collection → 只取支持 VEVENT 的集合（RFC 4791）。  ￼
	•	首次全量：用 REPORT（calendar-query）按 time-range 拉取资源
	•	增量：优先 RFC 6578 sync-collection（存 sync-token），否则退化为 etag 对比。  ￼
	•	事件比对：以 UID + RECURRENCE-ID 作为“事件实例键”，用 SEQUENCE/DTSTAMP 判断更新顺序（RFC 5545）。  ￼

如果是 ICS URL 订阅：
	•	定时 GET（带 If-None-Match / If-Modified-Since 省流量）
	•	拉到新内容就按 UID/RECURRENCE-ID 合并；删除可用“上一版快照 diff”推断（ICS 本身通常不会显式告诉你删了什么）

⸻

C) 你对外发布会话日程（最推荐：ICS 订阅）

你需要保证：
	•	VCALENDAR 基本字段：PRODID、VERSION:2.0、CALSCALE:GREGORIAN
	•	每个 VEVENT 有稳定 UID（不要每次生成都变）
	•	时区与重复规则按 RFC 5545 生成：DTSTART/DTEND、RRULE、EXDATE/RDATE、例外用 RECURRENCE-ID，必要时提供 VTIMEZONE。  ￼

以及工程细节（强烈建议做）：
	•	Feed URL 里带随机 token（避免公开泄露）
	•	返回支持 gzip、ETag、Last-Modified（提高 Google/Apple 拉取命中率）
	•	允许限定时间窗（比如过去 30 天到未来 1 年），避免超大 ICS

三、你大概率会遇到的“兼容性预期”
	•	Apple 订阅体验通常更顺滑（用户端也有明确入口）。  ￼
	•	Google 对“订阅型 ICS”更新可能延迟（常见每天/一天几次），别把“快速更新”写进产品承诺；如果需要更实时，建议用户走 CalDAV 账户连接或你专门做 Google API 读取。  ￼
	•	Google 的 CalDAV 必须 OAuth2，所以你做“外部导入 Google”时，优先走官方文档方式。  ￼
	•	iCloud/Apple 侧第三方访问通常依赖 App 专用密码（用户自行生成）。  ￼


## 日程相关功能
根据日程，定时启动录音
根据最后日程安排的时间，定时关闭录音
根据日程时间，切分长音频。
把会话和日程相关联。

假设用户的时间安排，都是使用日程工具计划好的。在Hemory中，自动的和日程工具保持关联。
可从日程表中查询和检索会议摘要。
可以根据日程的分组、主题描述、参加人，来给会话提供元数据支持。




# 主信息结构约束
保持目录、纯文件的形式，以确保数据的可兼容性。最小的使用数据。
