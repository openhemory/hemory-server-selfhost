## ADDED Requirements

### Requirement: MCP 服务器设置入口
iOS App SHALL 在 SettingsView 的「数据」section 中新增「MCP 服务器」行，使用 `server.rack` 图标和紫色主题色。

#### Scenario: 设置页显示 MCP 入口
- **WHEN** 用户打开设置页面
- **THEN** 在「数据」section 中显示「MCP 服务器」行，图标为 `server.rack`，副标题为「AI 工具数据访问」

#### Scenario: 已登录状态
- **WHEN** 用户已登录且有有效的 vault endpoint
- **THEN** 点击「MCP 服务器」行弹出设备管理 sheet

### Requirement: MCP 设备连接管理视图
iOS App SHALL 提供 MCPServerShareView，以 sheet 形式展示设备连接管理界面，支持创建新设备连接、查看已连接设备列表、撤销单个设备。

#### Scenario: 创建新设备连接
- **WHEN** 用户点击右上角 + 按钮
- **THEN** 弹出 alert 输入设备名称（如 "Claude Desktop"、"Cursor"）
- **WHEN** 用户输入名称并确认
- **THEN** 调用 `POST /mcp/keys` 创建设备 API Key，显示生成的 MCP 配置 JSON 和「复制配置」按钮
- **AND** 显示警告：「API Key 仅显示一次，请立即复制配置」

#### Scenario: 复制配置到剪贴板
- **WHEN** 用户点击「复制配置」按钮
- **THEN** 完整的 MCP 配置 JSON 被复制到系统剪贴板，按钮短暂显示「已复制」反馈

#### Scenario: 配置 JSON 格式
- **WHEN** 生成 MCP 配置 JSON
- **THEN** 配置 SHALL 符合以下格式：
  ```json
  {
    "mcpServers": {
      "hemory-vault": {
        "transport": {
          "type": "sse",
          "url": "<vault_endpoint>/mcp/sse"
        },
        "headers": {
          "Authorization": "Bearer hmk_<api_key>"
        }
      }
    }
  }
  ```

#### Scenario: 查看已连接设备列表
- **WHEN** 视图加载时
- **THEN** 调用 `GET /mcp/keys` 获取已创建的设备列表
- **AND** 每个设备显示：设备名称、脱敏 Key（`hmk_a1b2...ef01`）、最近使用时间
- **AND** 已撤销的设备显示删除线和「已撤销」标签

#### Scenario: 撤销设备连接
- **WHEN** 用户点击某设备的「撤销」按钮
- **THEN** 调用 `DELETE /mcp/keys/{prefix}` 撤销该设备的 API Key
- **AND** 刷新设备列表

#### Scenario: 无已连接设备
- **WHEN** 用户没有创建过任何设备连接
- **THEN** 显示提示文字：「暂无已连接设备，点击右上角 + 创建新连接」

### Requirement: 安全提示
iOS App SHALL 在 MCP 设备管理视图底部显示安全提示。

#### Scenario: 显示安全提示
- **WHEN** MCP 设备管理 sheet 展示时
- **THEN** 视图底部显示安全提示：「每个设备使用独立 API Key，可随时撤销单个设备的访问权限。Key 不会过期，但可以在此页面管理。」
