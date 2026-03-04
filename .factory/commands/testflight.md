---
description: 构建并发布 TestFlight（自动生成 changelog）
argument-hint: [changelog 覆盖内容]
---

自动分析最近的 git 提交，生成精炼的 changelog，然后执行 `tools/testflight.sh` 发布到 TestFlight。

**Input**: 可选提供 changelog 内容覆盖自动生成。如果未提供，则自动从 git log 生成。

**Steps**

1. **分析最近变更**

   获取上次 testflight tag 以来的提交：
   ```bash
   # 找到最近的 testflight tag
   git tag -l 'testflight/v*' --sort=-creatordate | head -1
   ```
   - 如果有 tag：`git log <tag>..HEAD --oneline`
   - 如果没有 tag：`git log --oneline -15`

2. **生成 changelog**

   如果用户提供了 changelog，直接使用。否则：
   - 从提交历史中提取关键变更
   - 合并相关改动为简洁描述
   - 中文，控制在 **100 字以内**（TestFlight 限制）
   - 格式：功能点用 `+` 连接，简洁有力
   - 示例：`Watch录音调度重构+时间线日历叠加+WiFi上传+离线认证+日志传输`

3. **确认版本信息**

   读取当前版本号和 build number：
   ```bash
   /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" app/Hemory/Info.plist
   /usr/libexec/PlistBuddy -c "Print :CFBundleVersion" app/Hemory/Info.plist
   ```
   展示：当前版本、即将递增的 build number、生成的 changelog。

4. **确认发布**

   使用 AskUser 让用户确认：
   - 展示 changelog 内容
   - 展示版本信息
   - 询问是否执行发布

5. **执行发布**

   用户确认后，直接执行脚本（用 `yes` 管道自动确认脚本内的交互式提示）：
   ```bash
   cd <repo_root> && yes | ./tools/testflight.sh -m "<changelog>" beta
   ```
  
  完全自主执行完这个脚本，并自行解决遇到的问题。

   使用 Execute 工具执行，设置足够的 timeout（构建+上传通常需要 10-20 分钟）。
   使用 `fireAndForget: true` 后台执行，然后周期性检查日志输出。

**Output**

展示执行结果：版本信息、构建状态、上传状态、Tag 信息。

**Guardrails**
- Changelog 严格控制在 100 字以内
- 不要包含 `fix:`、`feat:` 等 git commit 前缀
- 合并相似改动，避免重复
- 优先展示用户可感知的功能变化
