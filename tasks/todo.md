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
