## Context

### 当前状态

iOS App 启动认证流程：
1. `AppDelegate.didFinishLaunchingWithOptions` → `AuthManager.clearTokensOnLaunch()` 清空 Keychain 中所有 token
2. `AppState.checkAuthStatus()` → 检查 Keychain 中是否有有效 token（此时已被清空，必定 false）
3. 显示 `AuthView` → 用户点击 Sign in with Apple
4. `AuthManager.signInWithApple()` → 获取 Apple identity token → 调用 `POST /api/v1/auth/apple-login`
5. Router 返回 access_token → 存入 Keychain → `AppState.isAuthenticated = true` → 进入主界面

**问题**：步骤 4 中如果 router 不可用（网络故障、服务器维护、DNS 解析失败等），`loginToBackend` 抛出异常，用户卡在登录页。

当前离线模式仅在 `NWPathMonitor` 检测到网络完全不可用时才显示 Face ID 入口，但 router 不可用 ≠ 网络不可用（例如 Wi-Fi 正常但 router 服务宕机）。

### 本地数据存储

当前所有数据存储在 `Documents/Hemory/` 下，无用户级别隔离：
- `Hemory/conversations/YYYY/MM/DD/session_*/` — 会话数据
- `Hemory/cache/search_index.db` — 搜索索引
- `Hemory/voiceprints/` — 声纹数据
- `Hemory/task_queue.json` — 任务队列

`User.id = appleUserId`，但 Keychain 中的 user_data 每次启动都被清空，本地文件系统中没有用户标识。

### 约束

- iOS App 使用 iCloud 同步，iCloud 容器天然绑定 Apple ID（同一 Apple ID 的设备共享 iCloud 数据）
- Sign in with Apple 的 `ASAuthorizationAppleIDCredential` 包含 `user` 字段（Apple User ID），首次授权后可能不再返回 email/name
- 生物识别（Face ID/Touch ID）只能验证"当前设备持有者"，无法区分不同 Apple ID 用户

## Goals / Non-Goals

**Goals:**
1. Router 不可用时，Apple Sign In 成功后通过本地生物识别进入主界面（离线模式）
2. 本地数据按 Apple User ID 隔离，切换用户时加载对应数据
3. 保持离线模式的功能限制不变（只读本地数据）
4. 用户体验流畅：Apple Sign In → router 失败 → 自动提示离线模式 → Face ID → 进入主界面

**Non-Goals:**
- 不改变 router 端的任何逻辑
- 不改变 Watch App 的认证流程
- 不实现离线模式下的数据写入（录音、上传等）
- 不实现多用户同时登录（一次只有一个活跃用户）
- 不迁移 iCloud 容器结构（iCloud 天然按 Apple ID 隔离）

## Decisions

### Decision 1: Apple Sign In 优先，router 失败时降级到离线模式

**选择**：用户始终先执行 Sign in with Apple（获取 Apple identity token + Apple User ID），然后尝试调用 router。如果 router 调用失败，提示用户可以通过 Face ID 进入离线模式。

**替代方案**：
- A) 先检测 router 可达性再决定流程 → 增加启动延迟，且可达性检测本身可能不准确
- B) 直接用 Face ID 登录，不走 Apple Sign In → 无法获取 Apple User ID，无法做用户数据隔离

**理由**：Apple Sign In 是本地操作（ASAuthorizationController 不依赖网络），可以快速获取 Apple User ID。router 调用是唯一的网络依赖点，失败时降级最自然。

### Decision 2: Keychain 持久化 Apple User ID（不随启动清空）

**选择**：在 Keychain 中新增 `last_apple_user_id` 字段，登录成功后保存，启动时 **不清空** 此字段。`clearTokensOnLaunch()` 只清空 token 和 user_data，保留 `last_apple_user_id`。

**理由**：
- 离线模式需要知道"上次登录的是哪个用户"来加载对应数据
- Apple User ID 不是敏感凭证（不能用于 API 调用），持久化安全风险低
- 用于启动时判断是否需要数据目录切换

### Decision 3: 本地数据按 Apple User ID 隔离

**选择**：将数据根目录从 `Documents/Hemory/` 改为 `Documents/Hemory/users/<hashed_apple_user_id>/`，其中 hash 使用 SHA-256 前 16 位（与 router 端 user_id 生成规则一致）。

**目录结构**：
```
Documents/Hemory/
├── users/
│   ├── <hash_user_A>/
│   │   ├── conversations/
│   │   ├── cache/
│   │   ├── voiceprints/
│   │   └── task_queue.json
│   └── <hash_user_B>/
│       ├── conversations/
│       ├── cache/
│       ├── voiceprints/
│       └── task_queue.json
└── shared/              # 未来可能的共享数据（暂不使用）
```

**替代方案**：
- A) 不做隔离，所有用户共享数据 → 用户 A 能看到用户 B 的录音，隐私问题
- B) 用 Apple User ID 原文做目录名 → 泄露用户标识，且可能包含特殊字符

**迁移**：首次升级时，将现有 `Documents/Hemory/conversations/` 等目录移动到 `Documents/Hemory/users/<current_user_hash>/` 下。如果无法确定当前用户（从未登录过），保留在原位，下次登录成功后迁移。

### Decision 4: 认证流程状态机

**选择**：重新定义认证流程为状态机：

```
App Launch
    │
    ▼
Clear tokens (保留 last_apple_user_id)
    │
    ▼
Show AuthView (Sign in with Apple)
    │
    ▼
Apple Sign In 成功 → 获得 apple_user_id
    │
    ├─► 调用 router /api/v1/auth/apple-login
    │       │
    │       ├─► 成功 → 在线模式 → 进入主界面
    │       │
    │       └─► 失败（网络错误/超时/5xx）
    │               │
    │               ▼
    │           提示："服务器暂时不可用，是否以离线模式浏览本地数据？"
    │               │
    │               ├─► 用户选择"离线模式" → Face ID 验证
    │               │       │
    │               │       ├─► 成功 → 离线模式 → 加载该用户本地数据 → 进入主界面
    │               │       └─► 失败 → 保持在 AuthView
    │               │
    │               └─► 用户选择"重试" → 重新调用 router
    │
    └─► Apple Sign In 失败/取消 → 保持在 AuthView
```

### Decision 5: 区分"网络不可用"和"router 不可用"

**选择**：保留现有的 `NWPathMonitor` 网络检测，同时新增 router 调用失败的降级路径。两种场景统一进入离线模式，但触发方式不同：

| 场景 | 触发方式 | Apple User ID 来源 |
|------|---------|-------------------|
| 网络完全不可用 | AuthView 显示 Face ID 按钮 | Keychain 中的 `last_apple_user_id` |
| 网络可用但 router 不可用 | Apple Sign In 后 router 调用失败 | 刚获取的 `credential.user` |

## Risks / Trade-offs

### [Risk] 首次使用时无法离线登录
**场景**：用户从未成功登录过（Keychain 中无 `last_apple_user_id`），且网络不可用。
**Mitigation**：此场景下无本地数据可浏览，离线模式无意义。保持当前行为：显示"网络不可用，请连接网络后登录"。

### [Risk] 数据迁移失败
**场景**：从无隔离目录结构迁移到用户隔离目录时，文件移动失败（磁盘空间不足等）。
**Mitigation**：迁移失败时保留原目录结构，记录错误日志，下次启动重试。不阻塞用户使用。

### [Risk] 离线模式下的安全性降低
**场景**：离线模式仅通过 Face ID 验证，无服务端验证。
**Mitigation**：
- Face ID 绑定设备所有者，安全性足够
- 离线模式功能受限（只读），风险可控
- 网络恢复后提示用户重新登录获取完整功能

### [Risk] Apple User ID 在不同设备上不同
**场景**：同一 Apple ID 在不同设备上的 `credential.user` 值相同（Apple 保证），但如果用户撤销 App 授权后重新授权，可能获得新的 User ID。
**Mitigation**：此场景下视为新用户，创建新的数据目录。旧数据保留在原目录，不自动删除。

### [Trade-off] 启动时清空 token 但保留 Apple User ID
保留 `last_apple_user_id` 打破了"启动时清空所有认证数据"的安全策略。但 Apple User ID 不是可用于 API 调用的凭证，仅用于标识用户身份和数据目录，安全风险可接受。

## Open Questions

1. **数据迁移时机**：是在 App 启动时同步迁移，还是在后台异步迁移？同步迁移可能增加启动时间，异步迁移可能导致数据暂时不可见。
   → 建议：启动时同步迁移，因为迁移只发生一次且通常数据量不大（只是目录移动，不涉及文件复制）。

2. **router 调用超时时间**：当前 `URLSession` 默认超时 60 秒，对于登录场景太长。
   → 建议：设置 10 秒超时，快速失败后提示离线模式。
