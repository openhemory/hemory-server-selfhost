# cc-report - 代码与Token使用报告工具

一个用于统计项目token消耗和代码变更情况的命令行工具。

## 功能特性

### 1. Token使用统计
- 统计总token数量
- 分别统计输入和输出token
- 记录API调用次数

### 2. 代码变更统计
- 统计Git提交次数
- 统计新增代码行数
- 统计删除代码行数
- 统计修改代码行数（新增+删除）

### 3. 时间范围过滤
- 今天（默认）
- 过去7天
- 过去30天
- 全部时间

## 安装

```bash
cd tools
sudo ./install.sh
```

## 使用方法

### 查看统计报告

```bash
# 统计今天的数据
cc-report

# 统计过去7天的数据
cc-report --days 7

# 统计过去30天的数据
cc-report --days 30

# 统计全部数据
cc-report --all
```

### 添加Token使用记录

```bash
# 手动添加token使用记录
cc-report --add-token --input 1000 --output 500
```

### 查看帮助

```bash
cc-report --help
```

## 输出示例

```
============================================================
📊 代码与Token使用报告 - 今天
============================================================

🔤 Token使用统计:
  总Token数:    15,234
  输入Token:    10,123
  输出Token:    5,111
  API调用次数:  42

💻 代码变更统计:
  提交次数:     8
  新增代码行:   456
  删除代码行:   123
  修改代码行:   579

============================================================
```

## 数据存储

Token使用数据存储在项目根目录的 `.cc-report/token_usage.json` 文件中。

代码统计数据直接从Git历史中实时计算。

## 卸载

```bash
cd tools
sudo ./uninstall.sh
```

## 注意事项

1. 必须在Git项目目录中运行
2. Token统计需要手动添加记录（可以集成到API调用中自动记录）
3. 代码统计基于Git提交历史

## 集成建议

### 自动记录Token使用

可以在LLM API调用代码中添加自动记录功能：

```python
import subprocess

def call_llm_api(prompt):
    # 调用LLM API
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

### 定时报告

可以使用cron定时生成报告：

```bash
# 每天晚上10点生成报告并发送邮件
0 22 * * * cd /path/to/project && cc-report > /tmp/cc-report.txt && mail -s "Daily Report" user@example.com < /tmp/cc-report.txt
```
