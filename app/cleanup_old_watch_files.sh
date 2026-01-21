#!/bin/bash

# Hemory Watch App - 清理旧文件脚本
# 此脚本会删除已被新功能替代的旧文件
# 运行前请确保新功能已在 Xcode 中正确配置

WATCH_APP_DIR="/Users/bruce/git/hemorydesign/app/Hemory Watch App"

echo "🧹 Hemory Watch App 旧文件清理脚本"
echo "=================================="
echo ""
echo "以下文件将被删除（已被新功能替代）："
echo ""
echo "  1. ContentView.swift - 旧的主视图"
echo "  2. WatchAudioService.swift - 旧的音频服务"
echo "  3. WaveformView.swift - 旧的波形视图"
echo ""
echo "⚠️  警告：删除前请确保："
echo "  - 新文件已在 Xcode 项目中正确添加"
echo "  - 项目可以正常编译运行"
echo "  - 已备份重要数据"
echo ""
read -p "确认删除这些文件吗？(y/N): " confirm

if [[ $confirm != [yY] ]]; then
    echo "❌ 取消操作"
    exit 0
fi

echo ""
echo "开始删除..."

# 删除旧文件
if [ -f "$WATCH_APP_DIR/ContentView.swift" ]; then
    rm "$WATCH_APP_DIR/ContentView.swift"
    echo "✅ 已删除: ContentView.swift"
fi

if [ -f "$WATCH_APP_DIR/WatchAudioService.swift" ]; then
    rm "$WATCH_APP_DIR/WatchAudioService.swift"
    echo "✅ 已删除: WatchAudioService.swift"
fi

if [ -f "$WATCH_APP_DIR/WaveformView.swift" ]; then
    rm "$WATCH_APP_DIR/WaveformView.swift"
    echo "✅ 已删除: WaveformView.swift"
fi

echo ""
echo "🎉 清理完成！"
echo ""
echo "下一步："
echo "  1. 在 Xcode 中移除这些文件的引用（如果还存在）"
echo "  2. 添加新的目录到项目：Models, Services, ViewModels, Views, Intents"
echo "  3. 编译并测试项目"
