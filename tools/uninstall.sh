#!/bin/bash
# cc-report 卸载脚本

set -e

INSTALL_DIR="/usr/local/bin"
SCRIPT_NAME="cc-report"

echo "🗑️  卸载 cc-report 命令..."

# 检查是否有权限
if [ ! -w "$INSTALL_DIR" ]; then
    echo "❌ 错误: 没有写入 $INSTALL_DIR 的权限"
    echo "请使用 sudo 运行此脚本: sudo ./uninstall.sh"
    exit 1
fi

# 删除命令
if [ -f "$INSTALL_DIR/$SCRIPT_NAME" ]; then
    rm "$INSTALL_DIR/$SCRIPT_NAME"
    echo "✅ cc-report 已成功卸载"
else
    echo "⚠️  cc-report 未安装"
fi
