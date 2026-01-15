# Hemory

智能音频管理与分析系统

## 项目结构

```
hemorydesign/
├── app/                    # iOS 应用
│   └── Hemory/
│       ├── Core/           # 核心配置
│       ├── Data/           # 数据层 (Services)
│       ├── Domain/         # 领域层 (Entities)
│       ├── Presentation/   # 表现层 (Views)
│       └── Resources/      # 资源文件
├── router/                 # Python 后端
│   ├── app/
│   │   ├── api/v1/        # API 路由
│   │   ├── auth/          # 认证中间件
│   │   ├── models/        # 数据模型
│   │   ├── services/      # 业务服务
│   │   └── utils/         # 工具函数
│   └── agents/            # Agent 配置
└── hemory-spec-v2.0.md    # 技术规格文档
```

## 快速开始

### Router (后端)

```bash
cd router
chmod +x start.sh
./start.sh
```

服务将在 `http://localhost:8044` 启动。

### iOS App

使用 Xcode 打开 `app/` 目录，选择目标设备后运行。

## 技术栈

- **iOS**: Swift 5.9, SwiftUI, CoreML
- **Router**: Python 3.11+, FastAPI, Redis, Azure Blob Storage
- **声纹**: WeSpeaker (256-dim embeddings), pgvector
- **转录**: Azure Speech Services

## 环境变量

复制 `router/.env.example` 到 `router/.env` 并配置相关服务密钥。
