#!/bin/bash
# cc-report 安装脚本

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INSTALL_DIR="/usr/local/bin"
SCRIPT_NAME="cc-report"

echo "🔧 安装 cc-report 命令..."

# 检查是否有权限
if [ ! -w "$INSTALL_DIR" ]; then
    echo "❌ 错误: 没有写入 $INSTALL_DIR 的权限"
    echo "请使用 sudo 运行此脚本: sudo ./install.sh"
    exit 1
fi

# 复制脚本到安装目录
cp "$SCRIPT_DIR/$SCRIPT_NAME" "$INSTALL_DIR/$SCRIPT_NAME"

# 添加执行权限
chmod +x "$INSTALL_DIR/$SCRIPT_NAME"

echo "✅ cc-report 已成功安装到 $INSTALL_DIR"
echo ""
echo "使用方法:"
echo "  cc-report              # 统计今天的数据"
echo "  cc-report --days 7     # 统计过去7天的数据"
echo "  cc-report --days 30    # 统计过去30天的数据"
echo "  cc-report --all        # 统计全部数据"
echo ""
echo "添加token记录:"
echo "  cc-report --add-token --input 1000 --output 500"
