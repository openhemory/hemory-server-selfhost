# cc-report 实现总结

## 概述

已成功实现 `cc-report` 全局命令行工具，用于统计项目的token消耗和代码变更情况。

## 实现的功能

### 1. Token使用统计
- ✅ 统计总token数量
- ✅ 分别统计输入token和输出token
- ✅ 记录API调用次数
- ✅ 数据持久化存储（JSON格式）

### 2. 代码变更统计
- ✅ 统计Git提交次数
- ✅ 统计新增代码行数
- ✅ 统计删除代码行数
- ✅ 统计修改代码行数（新增+删除）
- ✅ 基于Git历史实时计算

### 3. 时间范围过滤
- ✅ 今天（默认）
- ✅ 过去7天（--days 7）
- ✅ 过去30天（--days 30）
- ✅ 全部时间（--all）

## 文件结构

```
tools/
├── cc-report          # 主程序脚本
├── install.sh         # 安装脚本
├── uninstall.sh       # 卸载脚本
└── README.md          # 使用文档
```

## 安装方法

```bash
cd tools
sudo ./install.sh
```

安装后，`cc-report` 命令将被复制到 `/usr/local/bin/`，可以在任何目录下使用。

## 使用示例

### 查看今天的统计
```bash
cc-report
```

### 查看过去7天的统计
```bash
cc-report --days 7
```

### 查看过去30天的统计
```bash
cc-report --days 30
```

### 查看全部统计
```bash
cc-report --all
```

### 添加token使用记录
```bash
cc-report --add-token --input 1000 --output 500
```

## 输出示例

```
============================================================
📊 代码与Token使用报告 - 过去7天
============================================================

🔤 Token使用统计:
  总Token数:    5,500
  输入Token:    3,500
  输出Token:    2,000
  API调用次数:  2

💻 代码变更统计:
  提交次数:     36
  新增代码行:   4,088
  删除代码行:   136
  修改代码行:   4,224

============================================================
```

## 数据存储

- Token使用数据存储在项目根目录的 `.cc-report/token_usage.json` 文件中
- 代码统计数据直接从Git历史中实时计算
- `.cc-report/` 目录已添加到 `.gitignore`

## 技术实现

### Token追踪
- 使用JSON文件存储token使用记录
- 每条记录包含时间戳、输入token、输出token
- 支持按时间范围过滤和聚合统计

### Git统计
- 使用 `git log` 获取指定时间范围的提交列表
- 使用 `git show --stat` 获取每个提交的代码变更统计
- 实时计算，不需要额外存储

### 项目检测
- 自动向上查找包含 `.git` 目录的项目根目录
- 支持在项目的任何子目录中运行

## 集成建议

### 1. 自动记录Token使用

在LLM API调用代码中添加自动记录：

```python
import subprocess

def call_llm_api(prompt):
    response = llm_client.chat(prompt)
    
    # 自动记录token使用
    subprocess.run([
        "cc-report",
        "--add-token",
        "--input", str(response.usage.input_tokens),
        "--output", str(response.usage.output_tokens)
    ])
    
    return response
```

### 2. 定时报告

使用cron定时生成报告：

```bash
# 每天晚上10点生成报告
0 22 * * * cd /path/to/project && cc-report > /tmp/cc-report.txt
```

### 3. CI/CD集成

在CI/CD流程中添加统计步骤：

```yaml
# .github/workflows/report.yml
name: Daily Report
on:
  schedule:
    - cron: '0 22 * * *'
jobs:
  report:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v2
      - name: Generate Report
        run: |
          sudo ./tools/install.sh
          cc-report --days 7
```

## 测试结果

✅ 所有功能测试通过：
- Token记录添加和统计
- 代码变更统计（基于Git历史）
- 时间范围过滤（今天、7天、30天、全部）
- 数字格式化（千位分隔符）
- 帮助信息显示

## 后续改进建议

1. **自动化集成**：在router的LLM服务中自动记录token使用
2. **可视化报告**：生成HTML或图表格式的报告
3. **多项目支持**：支持跨项目的统计汇总
4. **成本计算**：根据token价格计算实际成本
5. **导出功能**：支持导出为CSV或JSON格式
6. **告警功能**：当token使用超过阈值时发送通知

## 卸载方法

```bash
cd tools
sudo ./uninstall.sh
```
