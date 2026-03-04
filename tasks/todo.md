# 任务计划：testflight.sh 支持发布备注参数

## 待办
- [x] 审查 `tools/testflight.sh` 当前参数与上传流程
- [x] 增加 `-m "<100字变更说明"` 参数解析
- [x] 校验 `-m` 文本长度（不超过 100 字）
- [x] 将 `-m` 文本传入 Fastlane，用于 TestFlight 发布备注
- [x] 更新脚本帮助信息与使用示例
- [x] 验证脚本语法与关键路径（参数解析、上传命令）

## 验证标准
- `./tools/testflight.sh -m "示例说明" upload` 能正确解析参数并继续执行上传流程
- 备注为空时行为与原脚本兼容
- 超过 100 字时脚本明确报错并退出

## 回顾（完成后填写）
- `tools/testflight.sh` 新增 `-m/-h` 参数与用法提示；`-m` 超过 100 字会失败退出。
- 通过 `TESTFLIGHT_CHANGELOG` 向 Fastlane 透传发布备注。
- `app/fastlane/Fastfile` 新增可选 changelog 注入逻辑，`beta/upload` 均会带上备注。
- 验证通过：`bash -n`、`ruby -c`、`-h` 输出、超长 `-m` 报错、stub 上传链路（有/无备注）。

---

# 任务计划：发布后记录版本 Git Tag

## 待办
- [x] 确认 `tools/testflight.sh` 发布成功后的可插入点
- [x] 设计 Tag 命名规则（版本号 + build）
- [x] 在 `beta/upload` 成功后自动创建 Tag
- [x] 处理 Tag 已存在与仓库状态提示
- [x] 验证脚本语法与 Tag 创建链路

## 验证标准
- 发布成功后会生成对应版本 Tag
- Tag 已存在时不会中断发布流程，并给出明确提示
- 可看到下一步推送 Tag 的命令提示

## 回顾（完成后填写）
- 新增 Tag 规则：`testflight/v<version>-b<build>`，例如 `testflight/v2.0-b15`。
- `beta/upload` 成功后自动创建注解 Tag，备注会写入 Tag 注解信息。
- 若 Tag 已存在，仅提示并继续，不影响发布流程。
- 脚本会提示可执行的推送命令：`git -C "<repo>" push origin <tag>`。
- 验证通过：`bash -n`、`-h` 输出、stub 上传后触发 `git tag`、stub 的 Tag 已存在分支。

---

# 任务计划：iOS 录音上传在离开页面/后台时中断

## 待办
- [x] 审查 iOS 录音上传链路（页面层、上传队列、后台任务）
- [x] 修复上传队列在冷启动加载后未自动恢复的问题
- [x] 强化 App 生命周期触发，确保非页面依赖也会持续上传
- [x] 补齐后台上传所需配置（`UIBackgroundModes`）
- [x] 完成一次最小验证（编译级/静态检查）并记录结果

## 验证标准
- 不打开 `iPhone 录音` 页面，存在待上传文件时也会自动开始上传
- 从前台切到后台后，上传队列会继续尝试并可被系统后台任务接管
- 返回前台后，若仍有待上传，队列会自动恢复

## 回顾（完成后填写）
- `iPhoneVaultUploader` 新增 `resumePendingUploadsIfNeeded`，并在 `enqueue`、`loadPendingUploads`、`init` 场景自动拉起队列，修复“本地有待上传但不自动恢复”问题。
- `BackgroundTaskManager` 的音频上传后台任务改为调用统一恢复入口，等待条件从 `isUploading` 改为 `isQueueProcessing`，避免后台任务过早结束。
- `AppDelegate` 新增 `applicationDidBecomeActive` 钩子，回前台自动继续 pending 上传。
- `Hemory/Info.plist` 的 `UIBackgroundModes` 增加 `fetch` 与 `processing`，与现有 `BGAppRefreshTask/BGProcessingTask` 对齐。
- 验证通过：`xcodebuild -project Hemory.xcodeproj -scheme Hemory -configuration Debug -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build` 成功。

---

# 任务计划：合并优化 auto_split_timeline Prompt

## 待办
- [x] 读取现有 `auto_split_timeline.md` 与消费端解析约束
- [x] 合并用户给出的新规则（海明威风格 + GTD + 分段规则）到统一 Prompt
- [x] 精简重复描述，保留硬约束并提升可执行性
- [x] 快速检查文档语义与 JSON 输出约束一致性

## 验证标准
- Prompt 明确要求输出纯 JSON，且字段与现有 `ai_split.py` 兼容
- 明确禁止复述 ASR 专有名词/人名/产品名
- 明确四类分类、标题前缀、三段式摘要与字数范围

## 回顾（完成后填写）
- 已将 `auto_split_timeline.md` 升级为 `v1.5`，合并 ASR 抽象化、媒体识别、防碎片化、密集会议切割、Fragment 归类、海明威极简与 GTD 导向规则。
- 输出约束统一为“纯 JSON 对象”，保留 `segments` 结构、四类枚举、`[Category]` 标题前缀、`summary` 50-100 字和 `key_topics` 动宾结构要求。
- 已对照 `vault/src/hemory_vault/timeline/ai_split.py` 校验兼容性：字段名、分类枚举、JSON 解析方式均匹配。

---

# 任务计划：按用户修订再次合并优化 auto_split_timeline Prompt

## 待办
- [x] 对照用户新规范梳理差异（安全具象化、海明威式写作、三段式摘要）
- [x] 更新 `pi-bridge/defaults/prompts/auto_split_timeline.md`，合并并去重规则
- [x] 校验输出 JSON 结构与 `ai_split.py` 兼容
- [x] 自检标题、摘要、key_topics 的约束是否明确且可执行

## 验证标准
- Prompt 明确“禁止复述易错专有名词”，同时允许行业通用词、场景词、物品名
- `category` 仅包含 `Meeting/Media/Daily/Fragment` 四类，示例与说明一致
- 标题为 `[Category] + 动宾结构具体事件`，摘要包含“具体事件-核心推进-事实结果”三段语义
- 输出要求为纯 JSON 对象，字段名与现有消费端一致

## 回顾（完成后填写）
- `auto_split_timeline.md` 已升级为 `v1.6`，按用户修订重构为“安全具象化 + 精准分段 + 海明威式写作”三层结构。
- 规则从“全面抽象化”调整为“禁止高风险专有名词、保留行业通用词与场景物品名”，并加入正反示例降低歧义。
- 输出契约保持不变：纯 JSON、`segments` 数组、`start_time/end_time/duration_minutes/category/title/summary/key_topics` 全字段仍兼容 `ai_split.py`。
- 已明确 `Meeting/Media/Daily/Fragment` 四类枚举、`[Category]` 标题前缀、摘要 50-100 字与三段语义约束。

---

# 任务计划：Worker 的 Vault 连接默认禁用系统代理

## 待办
- [x] 梳理 Worker 中所有访问 Vault 的 HTTP 客户端创建点
- [x] 将 Vault 连接统一设置为默认不继承系统代理
- [x] 保持非 Vault 代码路径行为不变
- [x] 运行最小测试与静态检查，验证不回归

## 验证标准
- Worker 启动/轮询/处理任务/时间线相关的 Vault 请求均不再默认走 `http_proxy/https_proxy`
- 未配置代理时，访问局域网 Vault 地址不经代理转发
- 现有测试通过，至少覆盖 task fetch 与 timeline/rebuild 关键路径

## 回顾（完成后填写）
- 根因确认：Worker 的 Vault HTTP 客户端使用 `httpx.AsyncClient` 默认 `trust_env=True`，会继承系统 `http_proxy/https_proxy`，并非 Vault 服务器端问题。
- 已在所有 Vault 访问点显式设置 `trust_env=False`：`task_fetch/fetcher.py`、`processor.py`、`api.py` 健康检查、`pipeline/rebuild.py`、`pipeline/timeline.py`。
- 行为结果：未显式配置时，Vault 局域网地址默认直连，不再被系统代理劫持。
- 验证通过：`HOME=/tmp ./worker/.venv/bin/pytest worker/tests/test_task_fetch.py worker/tests/test_timeline.py worker/tests/test_timeline_rebuild.py -q`，`33 passed`。

---

# 任务计划：继续修订 selfhost-vault-auth 提案

## 待办
- [ ] 回顾现有 `openspec/changes/selfhost-vault-auth/proposal.md` 并定位不一致点
- [ ] 统一 self-host 认证流程为单管理员模型，移除冲突的 claim/invite 叙述
- [ ] 校准 Capabilities、Impact 与流程描述，确保端点/文件/模块命名一致
- [ ] 运行 OpenSpec 最小校验并记录结果

## 验证标准
- 提案内不再出现互相冲突的认证旅程（如“单用户”与“claim 邀请”并存）
- Vault/iOS/安全与部署章节对同一流程的表述一致
- Capabilities 与 Impact 中的接口、文件、实现范围与正文一致
- OpenSpec 校验命令执行成功，或失败原因已明确记录

## 回顾（完成后填写）
- 待填写
