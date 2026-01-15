#!/bin/bash
# Hemory Router 启动脚本

cd "$(dirname "$0")"

# 检查虚拟环境
if [ ! -d "venv" ]; then
    echo "Creating virtual environment..."
    python3 -m venv venv
fi

source venv/bin/activate

# 安装依赖
pip install -r requirements.txt -q

# 启动服务
echo "Starting Hemory Router on port 8033..."
uvicorn app.main:app --host 0.0.0.0 --port 8033 --reload
