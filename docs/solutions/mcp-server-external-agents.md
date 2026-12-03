# Reveric 对外提供 MCP Server 方案

## 1. 背景

### 现状

- Reveric 是基于 Flutter（桌面端 Windows / macOS / Linux + 移动端 Android）与本地 Drift/SQLite 的长篇小说与剧本创作工具，单实例运行由 `lib/shared/services/single_instance_service.dart` 保障。
- 仓库已在 `third/mcp_dart`（`mcp_dart: 2.4.3`）中引入 MCP SDK，包含服务端组件 `StreamableMcpServer`、`McpServer`、`StdioServerTransport`，并已内置 `ToolAnnotations`、`ClientElicitation`、`notifications/progress` 及 `tasks/*` 原语。应用目前通过 `lib/shared/services/mcp/` 接入外部 MCP 服务。
- 应用内 AI 工具层 `AiToolManager`（`lib/shared/services/ai/tools.dart`）已把作品库、章节、角色、世界观、大纲、伏笔、画布、关系图谱、剧本、分镜统一抽象为资源路径协议，具备 `/_schema` 自描述契约、`Read`/`Glob`/`Grep`/`GraphSearch`/`Create`/`Write`/`Edit`/`Replace`/`Remove` 全套读写能力，以及 `/works` 与 `/works/{work_id}/...` 跨作品寻址（`lib/shared/services/ai/tools_cross_work.dart`）。
- 现有 AI 工具按资源和操作决定如何写入。章节正文编辑等操作通过 `WorkingOverlayService` 记录 `working_changes`，提交后落入 `change_commits` 并在编辑器「修改历史」弹窗（`ChangeHistoryPanel`）中查看与回滚。创建作品、更新作品元数据、软删除章节等操作直接调用对应的领域服务。
- 结构化命令路由 `Run`（`lib/shared/services/ai/tools_run.dart`）配合 `ToolOperationManager` / `ToolOperationRegistry` / `ToolPermissionGate`（`lib/shared/services/ai/tool_operations.dart`）统一承接角色/物品/制片生图、素材、分镜、剪辑、文件、`ffmpeg` 及长耗时操作管理，并支持按操作声明 `RunPermission.required(...)` 审批与进度状态流。
- 子代理系统 `SpawnAgentHandler`（`lib/shared/services/ai/spawn_agent_handler.dart`）与 `SpawnAgentSessionRuns`（`lib/shared/providers/spawn_agent_run_providers.dart`）支持同步/后台运行、多轮 `SendAgentMessage` 传话续跑与 `StopAgent` 停止；技能系统 `handleAgentSkillTool`（`lib/shared/services/ai/tools_skill.dart`）支持按名加载内置/官方/用户技能。

### 问题

```text
问题 1：外部 Agent 工具无法直接访问与协同编辑 Reveric 作品资产
- 症状：使用 Claude Code、Cursor、Codex、OpenCode 等外部 Agent 工具的作者，无法让外部 Agent 直接读取 Reveric 中的作品结构、设定和关系图谱，或通过现有工具写回修改。
- 根因：Reveric 当前仅实现 MCP Client，未对外暴露本地 MCP Server；本地数据封装在多个 SQLite 内容库（按作品分库）和 Drift schema 中，外部工具直接操作数据库既不安全也没有领域语义。
- 影响：作者只能手动复制粘贴上下文，无法把 Reveric 作为外部 Agent 工作流中的权威创作知识库与写作后端。

问题 2：AiToolManager 与 SpawnAgentHandler 强绑定单个当前作品
- 症状：AiToolManager 构造函数强制要求非空的 _primaryContentService 与 workingOverlayService，CrossWorkAccess 只允许跨作品读、拒绝跨作品写（_crossWorkMutationDenied）；SpawnAgentHandler 绑定固定的 workContext、novelDatabase 与 parentSessionId。
- 根因：现有工具管理器面向「单作品聊天面板」设计，默认存在一个当前打开的作品和聊天会话。
- 影响：对外提供全局 MCP 时（用户可能停留在首页，或需要在多个作品间切换读写），无法直接复用现有工具层与子代理体系。
```

### 约束

1. **不破坏现有单作品 Chat 行为**：单作品聊天会话中 `AiToolManager` 的默认跨作品写拦截（只允许修改当前作品）必须保持不变。
2. **数据安全与 UI 一致性**：不能绕过运行中的 Reveric 进程直接从外部进程写 SQLite，避免 `SQLITE_BUSY` 锁冲突、编辑器脏状态覆盖及 Riverpod 流无法刷新。
3. **跨平台边界**。一期仅在 Windows、macOS 和 Linux 桌面端提供 MCP Server，设置和服务生命周期按平台隔离。
4. **复用现有依赖**：直接使用仓库内 `third/mcp_dart` 的 `StreamableMcpServer` 与 `McpServer`，不引入新的外部运行时或后端服务。
5. **不引入数据库 Schema Migration**：MCP Server 配置复用 `app_settings` KV 表（与 `McpSettings` 一致），父会话复用现有 `ai_chat_sessions` 表的 `metadata` 字段。

## 2. 目标

### 目标

按「先打通本地作品数据与技能后端，再扩展长耗时执行与动态审批」拆分为**两期交付**：

#### 一期：本地作品数据与技能后端（10 个工具）

1. **桌面端内置 MCP Server**。运行中的 Reveric 桌面端可通过设置页启停 Streamable HTTP MCP Server（`McpProtocol.stable`）。默认只允许本机连接，用户可开启「允许局域网访问」。客户端使用 `/mcp` 端点 URL 直接连接。
2. **默认全局多作品模式**：改造 `AiToolManager` 使 `primaryContentService` 与 `workingOverlayService` 可选；外部 Agent 无需依赖 UI 当前是否打开作品，直接通过 `/works` 和 `/works/{work_id}/...` 读写任意作品，且对 UI 已打开的作品自动复用同一 Drift `NovelContentDatabase` 实例。
3. **保留原生工具名暴露 10 个同步核心工具**：原样透出 `Read`、`Glob`、`Grep`、`GraphSearch`、`Create`、`Write`、`Edit`、`Replace`、`Remove`、`AgentSkill`，不重命名，利用 MCP 客户端自身的 server 命名空间隔离；全部零 LLM 调用、本地 SQLite 毫秒级返回，且不改动 `SpawnAgentHandler` 与 `AiChatSessionDao`。
4. **协议原生审批提示与历史回滚**：为所有工具声明 MCP `ToolAnnotations`（`readOnlyHint`、`destructiveHint`、`idempotentHint`、`openWorldHint`），由外部客户端（Claude Code / Cursor / Codex）原生决定只读放行、写入提示与破坏性确认；走 `WorkingOverlayService` 的写操作自动提交至 `change_commits`（`source: ai`），用户在编辑器「修改历史」弹窗（`ChangeHistoryPanel`）中直接查看 diff 与回滚。
5. **客户端接入**：桌面端 MCP 管理页提供服务开关、端口、「允许局域网访问」开关和活跃连接数，可复制端点 URL 及 Claude Code、Cursor、Codex 的配置片段。

#### 二期：长耗时执行层（`Run` + `SpawnAgent` + 进度与动态审批，+5 个工具，共 15 个）

6. **暴露 `Run` 结构化命令路由**：按全局 `work_id` 路由透出 `Run`（覆盖角色/物品/制片生图、`files`、`assets`、`stagings`、`styles`、`editing`、`ffmpeg`、`operations`、`providers`、`agent-skills`、`agent-rules`、`subagents`、`themes`、`sessions`、`map`、`debug`，排除 `mcp` / `settings` / `notify`），并由 `McpWorkAccess` 为目标作品装配生图与制片回调。
7. **暴露子代理多轮交互**：透出 `SpawnAgent`、`SendAgentMessage`、`StopAgent`、`GetAgentRun`，支持按 `work_id` 同步或后台委派 Reveric 内置/自定义子代理、多轮传话续跑与取消。
8. **统一进度推送与 MCP `Elicitation` 动态审批**：
   - `Run` 接入 MCP 专属 `ToolOperationManager`，将 `RunPermission.required(...)`（生图/视频/音频/转写/文件删读等高风险或计费动作）经 `ToolPermissionGate` 桥接到 MCP `Elicitation`（客户端不支持时按配置兜底），不在 Reveric 桌面端弹模态审批框。
   - 统一把 `ToolOperationRegistry.changes` 与 `SpawnAgent` 的 `onSubAgentEvent` 推送到 MCP `notifications/progress`，同时支持 `Run operations list/read/wait/cancel` 与 `GetAgentRun` / `StopAgent` 轮询和取消。

### 非目标

1. 不在 Reveric 桌面端实现阻塞式弹窗审批流或细粒度只读/写/删开关面板（审批统一由 MCP 协议层的 `ToolAnnotations` 与 `Elicitation` 承载）。
2. 不暴露宿主私有或高危工具：`Bash`、`PowerShell`、`ForkAgent`、`AskUser`、`SuggestNextAction`、`TodoWrite`，`Run` 中的 `mcp` / `settings` / `notify` 子命令，以及 Reveric 自己挂载的外部 MCP Client 工具（防止代理套娃与命令逃逸）。
3. 不提供独立于 Reveric 主进程的 headless CLI 或直连 SQLite 二进制；只支持 `stdio` 的客户端由用户使用 `mcp-remote` 等标准桥接工具连接本地 HTTP 端点。
4. 服务由桌面应用直接监听，不提供公网域名、端口转发或远程网关配置。
5. 不在 Android 端提供 MCP Server。
6. 两期内不实现 MCP `Resources`、`Prompts` 协议面，暂不强依赖 `io.modelcontextprotocol/skills` 或 `io.modelcontextprotocol/tasks` 扩展（保留后续对齐空间）。

### 成功信号

| 阶段 | 信号 | 验证方式 |
| --- | --- | --- |
| 一期 | 外部 MCP 客户端（如 Claude Code / Cursor / 集成测试客户端）完成 `initialize` → `tools/list`（含完整 `ToolAnnotations`）→ `tools/call` 全链路 | 自动化集成测试 + 真实客户端手动联调 |
| 一期 | 未打开作品时可执行 `Read /works` 并按作品路径读写；走 `WorkingOverlayService` 的改动自动落入 `change_commits`，在编辑器「修改历史」弹窗中可见且可回滚 | 单测 + 桌面端手动验证 |
| 一期 | 外部 Agent 加载 `AgentSkill` 后可直接按技能指令调用 `Read`/`Edit`/`Write` 完成任务，无工具名失配 | 集成测试 + 手动联调 |
| 一期 | 单作品 Chat 回归测试全部通过，跨作品写拦截未被破坏 | `fvm flutter test` 回归验证 |
| 二期 | 外部 Agent 通过 `Run` 完成跨作品生图/素材/制片操作，高风险或计费命令触发 MCP `Elicitation`（或按不支持时的降级策略执行），过程持续收到 `notifications/progress` | 集成测试 + 真实客户端手动联调 |
| 二期 | 外部 Agent 调用 `SpawnAgent` → `SendAgentMessage` → `StopAgent` 完整多轮生命周期无句柄泄漏；关闭 MCP session / 停服 / 删库时活跃子运行与 `Run` 操作均自动取消 | 单测 + 集成测试 |

## 3. User Stories

1. **作为同时使用外部 Agent（如 Claude Code / Cursor）与 Reveric 的作者**，我希望在 Reveric 设置里打开 MCP 开关并一键复制配置后，外部 Agent 就能直接读取我所有作品的章节、设定、大纲和关系图谱，以便省去反复手动复制上下文的成本。
2. **作为作者**，我希望外部 Agent 可以直接调用 Reveric 的写工具，由外部客户端基于工具注解提示读写/删除确认；对章节正文等走 `WorkingOverlay` 的修改，我可以在编辑器「修改历史」弹窗里直接查看 diff 并一键回滚。
3. **作为作者**，我希望外部 Agent 既能加载 Reveric 的 `AgentSkill`（如连续性检查、剧本写作规范），也能在二期直接通过 `Run`（如角色/场景生图、素材与分镜操作）和 `SpawnAgent`（如 `writer`、`plot_architect`、`review`）复用 Reveric 沉淀的创作与生成管线，并在外部客户端里看到实时进度、确认计费操作或随时中断。
4. **作为维护者**，我希望全局 MCP 直接复用 `AiToolManager`、`CrossWorkAccess`、`ToolOperationManager` 和 `SpawnAgentSessionRuns`，而不是维护第二套平行的 CRUD/执行 API，以便后续新增资源字段、命令或权限约束时自动同步生效。

## 4. 解决方案

### 方案对比

#### 1. 宿主形态与传输层

| 方案 | 做法 | 优点 | 缺点 | 结论 |
| --- | --- | --- | --- | --- |
| **A. 桌面端 App 内嵌 `StreamableMcpServer`** | 在运行中的 Reveric 桌面端进程内启动 HTTP MCP Server，按设置选择监听地址，复用 Riverpod 容器内的 `novelContentDatabaseProvider` 与 `WorkingOverlayService` | 零 SQLite 锁冲突；编辑中作品实时同步 diff；直接复用 `third/mcp_dart` 和全部领域服务；无需额外打包分发 | 依赖 Reveric 桌面端处于运行状态（配合系统托盘常驻可接受） | **推荐** |
| **B. 独立 `stdio` CLI 进程直连 SQLite** | 单独编译一个 Dart CLI 二进制，由外部客户端按 `stdio` 拉起并直接读写 SQLite 文件 | 不需要打开 GUI 即可调用 | 与运行中的 Reveric 进程并发写 SQLite 极易锁库或覆盖未保存编辑；无法通知 UI 刷新；打包/跨平台分发和代码签名维护成本高 | 放弃 |

#### 2. 全局多作品接入方式

| 方案 | 做法 | 优点 | 缺点 | 结论 |
| --- | --- | --- | --- | --- |
| **A. `AiToolManager` 支持可选 `primaryContentService` + `allowCrossWorkMutation`** | 改造现有 `AiToolManager` 与 `_ResourceCallContext`，无主作品时走全局模式，按 `/works/{work_id}/...` 动态获取对应作品的 `service` 与 `workingOverlay` | 单一真源，零重复代码；后续任何资源/schema 演进自动同步；单作品 Chat 默认行为完全不受影响 | 需要小幅改造 `tools.dart` 和 `tools_cross_work.dart` 的可空性与 lease 字段 | **推荐** |
| **B. 仿照 `AssistantToolDispatcher` 新写一套 MCP 专用工具分发器** | 为 MCP 单独编写一组 `list_novels` / `read_chapter` / `edit_chapter` 等工具 | 不触碰 `AiToolManager` | 无法复用 `/_schema`、统一路径契约、`AgentSkill` 指令中的工具用法和 `WorkingOverlay` 事务保护，维护双份实现 | 放弃 |

#### 3. 工具命名策略

| 方案 | 做法 | 优点 | 缺点 | 结论 |
| --- | --- | --- | --- | --- |
| **A. 保留原生工具名（`Read` / `Edit` / `SpawnAgent` 等）** | 直接按 `AiToolManager` 原名注册到 `McpServer` | 外部 MCP 客户端统一按 `mcp__<server_name>__<tool>` 隔离，不会撞名；`tools.dart` 错误引导与 `AgentSkill` 文档内的工具名 100% 匹配 | 极少数不做命名空间隔离的自定义客户端可能与内置工具重名（可通过客户端配置别名解决） | **推荐** |
| **B. 统一加 `reveric_` 前缀** | 注册为 `reveric_read` / `reveric_edit` 等 | 即使无命名空间隔离也不重名 | 造成 `mcp__reveric__reveric_read` 冗余；且与 `AgentSkill` 指令及 `recovery.tool` 中的工具名不一致，需要额外重写/映射 | 放弃 |

### 决策

推荐方案：**桌面端 App 内嵌 `StreamableMcpServer` + 全局可选主作品 `AiToolManager` + 保留原生工具名 + 两期渐进交付（一期 10 个本地数据/技能工具 + `ToolAnnotations`，二期扩展 `Run` + `SpawnAgent` + `notifications/progress` + `Elicitation` 动态审批）**。

选择理由：
1. `third/mcp_dart` 已有成熟的 `StreamableMcpServer`、`ToolAnnotations`、`ClientElicitation` 与 `notifications/progress`，`novelContentDatabaseProvider(databasePath)` 已有跨页面共享内容库实例的缓存机制，内嵌方案工程量最小且数据一致性最高。
2. 一期仅暴露 10 个同步本地工具（零 LLM 调用、不改 `SpawnAgentHandler` / `AiChatSessionDao`），先把作品读写、`AgentSkill`、`ToolAnnotations` 与「修改历史」自动提交闭环上线，风险低、见效快。
3. 二期在复用同一 `McpWorkAccess` 与宿主基座的前提下，统一接入 `Run`（生图/素材/分镜/剪辑/操作管理）与 `SpawnAgent` 家族，并用 MCP `Elicitation` 承接 `RunPermission.required(...)` 动态审批、用 `notifications/progress` 统一推送进度，避免桌面端弹窗阻塞外部客户端。

### 用户操作与信息归属

**主流程（桌面端）**：
1. 用户进入首页左侧「MCP」管理页（`lib/desktop/widgets/agent_management/mcp_page.dart`），切换到「本地 MCP 服务」区域/Tab。
2. 开启「对外提供 MCP 服务」后，Reveric 默认监听 `127.0.0.1:19527`。端口可设置为 `1024..65535`。打开「允许局域网访问」后，Reveric 监听所有 IPv4 接口。
3. 服务启动后，界面显示运行状态、端点和活跃连接数。本机客户端使用 `http://127.0.0.1:<port>/mcp`。开启局域网访问后，其他设备使用 `http://<Reveric 主机的局域网 IP>:<port>/mcp`。
4. 若端口被占用或绑定失败，界面显示具体错误原因（不静默吞错），开关保持可编辑状态，允许用户修改端口后重试。
5. 外部 Agent 连接后，一期可通过 MCP 读取 `/works`、读写指定 `/works/{work_id}/...` 与加载 `AgentSkill`（外部客户端根据 `ToolAnnotations` 原生处理读写/删除确认）；二期可进一步调用 `Run`（读写、生图等，高风险或计费操作经 MCP `Elicitation` 在外部客户端侧确认）与 `SpawnAgent`。
6. 已打开作品的编辑器通过共享的 `NovelContentDatabase` 实时刷新；经由 `WorkingOverlayService` 写入的改动（含一期写工具、二期走 overlay 的 `Run` 写入及 `SpawnAgent` 产出）会自动提交为 `change_commits`（`source: ai`），用户直接在编辑器「修改历史」弹窗（`ChangeHistoryPanel`）中查看 diff、回滚整次提交或恢复到历史版本。
7. 用户关闭开关或退出 Reveric 桌面端时，服务停止监听、关闭所有活跃 MCP session，并自动取消这些 session 下尚未结束的 `SpawnAgent` 运行与 `Run` 异步操作。

| 内容 / 状态 | 保存该内容的业务对象 | 可编辑入口 | 其他视图如何使用 | 修改后的影响 |
| --- | --- | --- | --- | --- |
| MCP Server 配置（`enabled`、`port`、`allowLanAccess`；二期新增 `elicitationFallbackPolicy`） | `AppSettingsDao`（键为 `mcp_server_settings`） | 桌面端 MCP 管理页「本地 MCP 服务」区 | `mcpServerServiceProvider` 监听配置并启停服务 | 服务运行时修改端口或切换局域网访问会按新配置重新监听，并关闭旧 MCP 会话；`elicitationFallbackPolicy` 即时生效 |
| MCP Server 运行态（stopped / starting / running / error、boundPort、activeSessions、二期含 activeSubAgentRuns / activeOperations） | `McpServerService` 内存状态流 | 仅由服务生命周期更新（只读展示） | MCP 管理页状态徽章与连接计数 | 端口冲突或重启时实时反映在 UI |
| 外部 Agent 产生的作品变更 | 现有领域表及适用操作的 `working_changes` + `change_commits` 记录 | 外部 MCP 写工具（及二期 `Run` / `SpawnAgent`） | 现有作品界面及编辑器「修改历史」弹窗（`ChangeHistoryPanel`） | 走 `WorkingOverlayService` 的写入自动提交进修改历史，支持按提交回滚与版本恢复；直写操作按现有语义生效 |
| MCP 派生的子代理会话与消息（二期） | 父子会话存在应用主库的 `ai_chat_sessions`，子会话消息存在目标作品库的 `ai_chat_messages` | `SpawnAgent` / `SendAgentMessage` / `StopAgent` | 普通聊天列表及计数过滤 `metadata.source == 'mcp'` 的父会话 | 每个子会话独占一个同作品的父会话，续跑复用这对记录 |

### 核心原则

1. **单一真源**：所有领域读写、命令路由、参数校验、错误归一化和 `WorkingOverlay` 变更均由 `AiToolManager` 与 `ToolOperationManager` 执行，MCP 层只做协议桥接与作用域路由。
2. **绝不双开活跃作品库**：复用 `NovelContentDatabase(storedPath)` 内部的静态引用计数缓存（按 `_normalizedDatabasePath` 归一化），UI 已打开的作品共享同一 Drift 实例；非活跃作品在 lease 释放后引用计数归零并关闭连接。
3. **协议原生审批优先**：一期通过静态 `ToolAnnotations` 交由外部客户端决定工具级确认；二期通过 MCP `Elicitation` 承接 `RunPermission.required(...)` 动态审批（不支持的客户端按兜底策略处理），绝不在 Reveric 桌面端弹出阻塞式模态确认窗。
4. **访问范围**：服务和「允许局域网访问」默认关闭。服务器按监听地址接受连接，开放的操作由工具白名单与 `Run` 子命令白名单决定。
5. **会话关闭与删库清理**：收到客户端显式结束会话的 `DELETE`、服务关闭/重启、App 退出或 UI 删除作品（`onBeforeDeleteContentDatabase`）时，取消受影响的活跃 `SpawnAgentRun` 与 `ToolOperationManager` 操作，等待运行收尾后再释放作品库借用。

### 关键假设

| 假设 | 如果不成立 | 应对 |
| --- | --- | --- |
| 外部 Agent 发起调用时 Reveric 桌面端保持运行（前台或系统托盘） | 外部客户端连接返回 `ECONNREFUSED` | 客户端提示先启动 Reveric；桌面端引导开启最小化到托盘 |
| 外部 MCP 客户端允许等待长耗时的同步调用 | 客户端可能先于子代理返回而超时 | 同步执行时发送 `notifications/progress`。耗时任务可用 `background: true` 启动，再用 `GetAgentRun` 查询结果 |
| `NovelContentDatabase(storedPath)` 按规范化路径维护全局引用计数缓存 | 同一作品出现两个 Drift 连接或非活跃库无法释放 | `McpWorkAccess` 统一走 `NovelContentDatabase(storedPath)` 借用，并在 lease `release()` 时调用 `db.close()` 扣减引用计数 |

## 5. 方案实施

### 5.1 模型设计

#### `McpServerSettings`（`lib/shared/models/mcp_server/config.dart`）

持久化于 `app_settings` 表，key 为 `mcp_server_settings`（JSON 字符串）：

```text
McpServerSettings
- enabled: bool (默认 false)
- port: int (默认 19527，合法范围 1024..65535)
- allowLanAccess: bool (默认 false)
- elicitationFallbackPolicy: String (二期新增，'deny' | 'allow'，默认 'deny'：
    外部客户端不支持 MCP Elicitation 时，对 Run 中声明 RunPermission.required(...) 的
    高风险/计费操作默认拒绝或放行)
```

- **监听地址**由 `allowLanAccess` 决定。关闭时使用 `127.0.0.1`，开启时使用 `0.0.0.0`。后者监听所有 IPv4 接口，实际可达范围取决于设备网络和系统防火墙。
- **反序列化**：`allowLanAccess` 缺失时按 `false` 读取，`elicitationFallbackPolicy` 缺失或非法时按 `'deny'` 读取。JSON 损坏或必需字段无效时使用关闭状态、默认端口和本机监听，并记录 warning 日志。

#### `McpServerRuntimeState`（`lib/shared/models/mcp_server/runtime_state.dart`）

```text
McpServerStatus: stopped | starting | running | error

McpServerRuntimeState
- status: McpServerStatus
- boundPort: int?
- activeSessionCount: int
- activeSubAgentRunCount: int   // 二期
- activeOperationCount: int     // 二期（Run 长耗时操作数）
- errorMessage: String?
```

#### 对外暴露的 MCP Tool 清单、分期与 `ToolAnnotations`

以下工具均以**原名**注册到 `McpServer`，`inputSchema` / `outputSchema` 直接取自 `AiToolManager.allToolDefs()`，并在 MCP 注册层补充 `ToolAnnotations` 与全局作用域所需的 `work_id`：

| 阶段 | 工具名 | 来源 | `ToolAnnotations`（`readOnly` / `destructive` / `idempotent` / `openWorld`） | 全局 MCP 模式契约说明 |
| --- | --- | --- | --- | --- |
| 一期 | `Read` | `AiToolManager` | `true / false / true / false` | 支持 `/`、`/_schema`、`/works`、`/works/{work_id}/...`；不带 `work_id` 访问作品资源返回 `work_id_required` |
| 一期 | `Glob` | `AiToolManager` | `true / false / true / false` | `path` / `pattern` 需带 `/works/{work_id}/...` |
| 一期 | `Grep` | `AiToolManager` | `true / false / true / false` | `path` / `glob` 需带 `/works/{work_id}/...` |
| 一期 | `GraphSearch` | `AiToolManager` | `true / false / true / false` | `work_id` 在全局模式下为必填 |
| 一期 | `Create` | `AiToolManager` | `false / false / false / false` | 支持 `/works` 创建新作品，及 `/works/{work_id}/...` 下现有 `Create` 支持的资源 |
| 一期 | `Write` | `AiToolManager` | `false / false / true / false` | 支持 `/works/{work_id}` 更新作品元数据，以及 `/works/{work_id}/...` 下现有 `Write` 支持的资源 |
| 一期 | `Edit` | `AiToolManager` | `false / false / false / false` | 需带 `/works/{work_id}/...`，沿用现有编辑行为并自动提交进 `change_commits` |
| 一期 | `Replace` | `AiToolManager` | `false / false / false / false` | 需带 `/works/{work_id}/...`，沿用现有批量替换行为并自动提交进 `change_commits` |
| 一期 | `Remove` | `AiToolManager` | `false / true / true / false` | 需带 `/works/{work_id}/...`，沿用现有删除行为（含章节软删除），标记为破坏性以便客户端重点确认 |
| 一期 | `AgentSkill` | `AiToolManager` | `true / false / true / false` | 全局可用，按 `name` 加载已启用的内置/官方/用户技能完整指令 |
| 二期 | `Run` | `AiToolManager` | `false / true / false / true` | 增加可选顶层参数 `work_id`：全局命名空间（`help` / `providers` / `debug` / `agent-skills` / `agent-rules` / `subagents` / `themes` / `operations`）可省略；作品作用域命令（`character` / `item` / `production` 生图、`files`、`assets`、`stagings`、`styles`、`editing`、`ffmpeg`、`sessions`、`map`）必填 `work_id`，缺省返回 `work_id_required`；显式禁用 `mcp`、`settings`、`notify` 子命令；细粒度审批走 MCP `Elicitation` |
| 二期 | `SpawnAgent` | `McpSpawnBridge` | `false / false / false / true` | 增加必填 `work_id`。默认 `background: false`，等待执行结果并支持 `notifications/progress`。`background: true` 在启动成功后返回 `{ok, status: "running", session_id, run_id, work_id}` |
| 二期 | `SendAgentMessage` | `McpSpawnBridge` | `false / false / false / true` | 接收 `session_id`、`message`（可选 `wait: bool`，默认 `false`）；目标子会话运行中则投递到 `_inbox`，已结束则调用 `resume` 续跑 |
| 二期 | `StopAgent` | `McpSpawnBridge` | `false / false / true / false` | 接收 `session_id`，请求停止该子会话当前活跃 run 并返回确认 |
| 二期 | `GetAgentRun` | `McpSpawnBridge` | `true / false / true / false` | 接收 `session_id`，只读查询后台或已结束子运行的当前状态、最新活动摘要与最终输出 |

#### MCP `instructions` 动态构造

每个 MCP session 初始化时，在 `McpServerOptions.instructions` 中注入以下引导。目录完整保留条目与触发条件，不设条目数、单条长度或总长度上限。
1. **全局路径指南（一期）**：先 `Read(path: "/works")` 获取 `work_id`，再用 `/works/{work_id}/...` 读写；不确定资源字段或操作时查 `Read(path: "/_schema")`。
2. **`<available_agent_skills>`（一期）**：列出所有当前启用的技能 `name` 和完整的 `when_to_use`。触发条件为空时使用技能描述。技能正文和参考资料由客户端按需读取。
3. **`Run` 命令入口提示（二期）**：说明全局命令与作品作用域命令的 `work_id` 传递方式，先调 `Run(command: "help")` 发现子命令，长耗时操作可用 `Run(command: "operations list/read/wait/cancel ...")` 管理。
4. **`<available_subagents>`（二期）**：当前启用的子代理 `name` 与职责简介（供 `SpawnAgent` 选择）。

### 5.2 对象关系与连接拓扑

```text
External Agent (Claude Code / Cursor / Codex)
   |
   |  HTTP POST/GET/DELETE (Streamable HTTP)
   v
StreamableMcpServer (127.0.0.1 或 0.0.0.0，路径 /mcp，McpProtocol.stable)
   |
   ├── 服务级共享层（归 McpServerService 持有，跨连接/无状态请求复用）
   │     ├── [一期] AiToolManager (primaryContentService: null, workingOverlayService: null,
   │     │          allowCrossWorkMutation: true, workCreationService: novelActions)
   │     │      ├── [一期] McpWorkAccess (implements CrossWorkAccess)
   │     │      │      └── NovelContentDatabase(storedPath) 引用计数共享缓存
   │     │      │            ├── NovelContentService(...).forNovel(workId)
   │     │      │            ├── WorkingOverlayService(...).forNovel(workId)
   │     │      │            ├── AiNovelWriter / AiCreateLocationCallback
   │     │      │            └── [二期] imageGenerationCallback / imageEditCallback /
   │     │      │                     productionStyleServiceBuilder / ProductionToolHost
   │     │      └── [二期] ToolOperationManager (MCP 专属实例)
   │     │             ├── ToolOperationRegistry (changes 流 → MCP notifications/progress)
   │     │             └── McpElicitationPermissionGate (ToolPermissionGate → MCP Elicitation / fallback)
   │     └── [二期] McpSpawnBridge
   │            ├── 内存层：全局活跃运行表 activeRuns[subSessionId] -> (workId, parentSessionId, mcpSessionId, handler, runs)
   │            └── 持久层：ai_chat_sessions（主库，metadata.source == 'mcp'）+ ai_chat_messages（作品库）
   |
   └── 传输层会话（1:N per MCP-Session-Id；无状态请求为单次临时 McpServer）
         └── McpServer (mcp_dart) → 透传 mcpSessionId、progressToken、clientCapabilities(elicitation) 与取消信号
```

### 5.3 关键业务流程

#### 流程 1：服务启动与会话建立

```text
1. App 启动（桌面端）→ mcpServerServiceProvider 读取 McpServerSettings
2. 若 enabled == true：
   a. 构造 StreamableMcpServer(
        host: settings.allowLanAccess ? '0.0.0.0' : '127.0.0.1',
        port: settings.port,
        path: '/mcp',
        protocol: McpProtocol.stable,
        enableDnsRebindingProtection: false,
        serverFactory: _createSessionServer,
      )
   b. 调用 server.start()
   c. 成功 → 发布 status=running, boundPort=server.boundPort
   d. 失败（SocketException 端口占用等）→ 记录错误日志，发布 status=error, errorMessage=...（不崩溃 App）
3. 外部请求到达 /mcp：
   工厂使用 McpServerOptions(protocol: McpProtocol.stable)。
   - MCP 2025-11-25 及更早客户端通过 initialize 建立有状态传输会话，后续请求携带 MCP-Session-Id。
   - MCP 2026-07-28 无状态客户端通过 server/discover + 按请求 _meta 直接调用（sessionId 为空），共享服务级工具与 McpSpawnBridge，不产生按连接泄漏的资源。
```

#### 流程 2：全局模式工具调用与连接复用

```text
1. 外部 Agent 调用 Edit(path: "/works/nov_123/chapters/ch_1/content", old_text: "...", new_text: "...")
2. McpServer 转发至该 session 的 AiToolManager.executeTool(
     name: 'Edit',
     input: ...,
     context: ToolExecutionContext(sourceSessionId: 'mcp_<mcpSessionId>', sourceTurnId: callId),
   )
3. AiToolManager._handleCrossWorkMutation：
   a. 解析 targetWorkId = 'nov_123'
   b. 因 allowCrossWorkMutation == true，放行并进入 _withCrossWork('nov_123', 'Edit', ...)
   c. 调用 McpWorkAccess.acquire('nov_123')：
      - 从 AppDatabase.novelDao.get('nov_123') 校验作品存在且非 draft
      - 通过 NovelContentDatabase(storedPath) 获取按规范化路径引用计数缓存的共享 Drift 实例（与 UI 共享同一实例；lease release 时调用 db.close() 扣减计数）
      - 构造 NovelContentService(db, novelActionsService: ..., imageLibraryService: ...).forNovel('nov_123') 与 WorkingOverlayService(db, contentService, novelActionsService: ...).forNovel('nov_123')
      - 同步提供该作品对应的 novelWriter 与 createLocationCallback
   d. 在 Zone 中绑定 _ResourceCallContext(service, workingOverlay, novelReader, novelWriter, createLocationCallback, scope)
   e. 执行 _handleEdit：精确匹配 old_text → 调用 workingOverlayService.stageTextChange(...) 落库
   f. 写入类工具（Create / Write / Edit / Replace）执行成功后，在释放 lease 前对本次 sourceSessionId 产生的 active AI working_changes 调用 workingOverlay.commitActiveAiChangesForSession(..., message: 'history.commit_message.auto_commit_ai_changes')（与 PluginDataService 一致），使改动直接落入 change_commits，可在编辑器「修改历史」弹窗查看 diff 与回滚
   g. 返回规范化结果（含绝对路径 /works/nov_123/chapters/ch_1/content 与 work_id）
4. 若工具返回 result['ok'] == false 或含非空 'error'：
   - MCP bridge 封装为 CallToolResult(isError: true, content: [TextContent(jsonEncode(result))])
5. 若外部 Agent 未传 work_id（例如 Edit(path: "/chapters/ch_1/content", ...)）：
   - _handleCrossWorkMutation 检测到无主作品且无 targetWorkId，直接返回：
     {ok: false, error_code: "invalid_argument", error: "work_id is required in global mode.", hint: "Read /works first, then use /works/{work_id}/..."}
```

#### 流程 3（二期）：`Run` 工具执行、生图回调、动态审批与进度推送

```text
1. 外部 Agent 调用 Run(command: "character generate-avatar ...", work_id: "nov_123")
2. 路由与安全白名单检查：
   a. 解析一级命名空间；若命中禁用列表（mcp / settings / notify），直接返回 {ok: false, error_code: "forbidden", ...}。
   b. 若为全局命令（help / providers / debug / agent-skills / agent-rules / subagents / themes / operations），允许省略 work_id 直接执行。
   c. 若为作品作用域命令（character / item / production / files / assets / stagings / styles / editing / ffmpeg / sessions / map），要求携带 work_id；缺失时返回 work_id_required。
3. 作品作用域装配（McpWorkAccess.acquire(workId)）：
   - 复用共享 NovelContentDatabase、NovelContentService 与 WorkingOverlayService。
   - 额外为目标作品装配 imageGenerationCallback、imageEditCallback、productionStyleServiceBuilder 与 ProductionToolHost，注入 _ResourceCallContext。
4. 动态审批（ToolOperationManager + McpElicitationPermissionGate）：
   - 当命令声明 RunPermission.required(...)（如 generation.image、generation.video、generation.audio、media.transcribe、files.read、files.remove）时，ToolOperationManager 进入 waiting_approval 并回调 McpElicitationPermissionGate。
   - 若当前 MCP 客户端在 initialize 阶段声明支持 elicitation 能力：服务端发起 MCP elicitation/create（表单模式，展示操作类型、目标作品、参数摘要与批准/拒绝布尔项），等待用户在外部客户端内确认；拒绝或取消则操作直接转 cancelled。
   - 若客户端未声明 elicitation 能力：按 McpServerSettings.elicitationFallbackPolicy 处理——默认 'deny'，直接返回明确错误说明（含需确认的权限项与降级策略提示）；若用户已在设置中显式切换为 'allow'，则直接放行。全流程绝不在 Reveric 桌面端弹模态审批窗。
5. 进度推送与异步控制：
   - 订阅 ToolOperationRegistry.changes：当操作状态或进度变化时，若请求携带 progressToken，实时向客户端发送 MCP notifications/progress（带阶段文案与完成比例）。
   - 若命令以异步模式返回 operation_id，外部 Agent 可通过 Run(command: "operations list/read/wait/cancel ...") 查询进度、等待完成或取消。
   - MCP 请求取消信号同步桥接到 ToolOperationManager.cancel(operationId)。
6. 写入自动提交：
   - 若本次 Run 命令通过 WorkingOverlayService 产生 active AI 变更，释放 lease 前自动调用 commitActiveAiChangesForSession(..., message: 'history.commit_message.auto_commit_ai_changes') 落入 change_commits，确保「修改历史」弹窗可见且可回滚。
```

#### 流程 4（二期）：`SpawnAgent` / `SendAgentMessage` / `StopAgent` 多轮交互与统一清理

```text
[启动 SpawnAgent]
1. 外部 Agent 调用 SpawnAgent(work_id, agent, name, task, background: false)
2. McpSpawnBridge 校验 work_id 存在，通过 McpWorkAccess 获取目标作品的 lease（含 db、contentService、workingOverlay 及生图/制片回调）
3. 为本次新建的子会话分配独立的 parentSessionId（格式 mcp_parent_<uuid>，便于与普通 MCP 工具的 sourceSessionId 统一口径），记录目标 novelId = work_id。即使两次 SpawnAgent 指向同一作品，也各自分配父会话。
4. 构造目标作品作用域的 SpawnAgentHandler：
   - workContext：从 Novel + contentKind 组装
   - defaultProviderId / defaultModel：取用户全局默认 AI 供应商与模型（若子代理自身未配置专用模型）；均未配置时返回明确的 failed_precondition 错误
   - resourcesResolver：为该子运行创建独立 ProviderClient 与绑向该 work_id 的 AiToolManager（复用目标作品共享 db 与 workingOverlay）
   - onSubAgentEvent：按节流间隔（每 2s 或每个 tool start/finish）向客户端发送 MCP notifications/progress（若请求带 progressToken）
5. 使用同一个 parentSessionId 装配 handler 与 SpawnAgentSessionRuns。每次调用分配独立非空的 callId 与 sourceTurnId（满足 SpawnAgentSessionRuns 后台运行与重复 callId 校验），并令 ToolExecutionContext.sourceSessionId = parentSessionId。
   - start(...) 生成 subSessionId。桥接层在服务级全局活跃运行表 activeRuns[subSessionId] 登记 (workId, parentSessionId, mcpSessionId, handler, runs)；运行结束并完成落库后即从 activeRuns 移除。
   - 在首次运行的 _startPersistedRun 中，用同一个应用主库事务写入父子会话。父会话用普通 INSERT，id = parentSessionId，novelId = work_id，mode = 'chat'，metadata = {'source': 'mcp'}。子会话用生成的 subSessionId，关联同一个 novelId 和 parentId = parentSessionId，metadata 同样记录来源。
   - 父会话 ID 冲突或任一写入失败时回滚事务。首次启动在提交前失败时，返回启动错误并移除未建成的索引。首次写入事务只访问应用主库。
6. 若 background == false：
   - 将 MCP 请求的取消信号桥接到 run.cancel(source: 'mcp_client_cancelled')
   - await run.result，返回 {ok, output, session_id, run_id, work_id}
7. 若 background == true：
   - 等待 run.started 确认启动成功后返回 {ok: true, status: 'running', session_id, run_id, work_id}。启动失败时返回 run.result 中的错误。
   - 运行完成后通过 MCP logging notification 推送完成摘要，且可通过 GetAgentRun(session_id) 读取完整输出
8. 子运行收尾（无论是 SpawnAgent 还是 SendAgentMessage 续跑，正常结束或取消）：对目标作品的 workingOverlay 调用 commitActiveAiChangesForSession(parentSessionId, message: 'history.commit_message.auto_commit_ai_changes')，将子代理本轮写入自动提交进 change_commits，供用户在「修改历史」弹窗查看与回滚。

[状态查询 GetAgentRun（支持跨连接/重启恢复）]
1. 外部 Agent 调用 GetAgentRun(session_id)
2. 先查服务级 activeRuns[session_id]：
   - 命中 → 返回 {ok: true, status: 'running', session_id, run_id, work_id, activity: ...}
3. 未命中 → 回退查数据库 AppDatabase.aiChatSessionDao.getById(session_id)（校验 metadata.source == 'mcp' 且 parentId 非空；不存在则返回 not_found）：
   - 读取 spawn_run_status（若库里仍为 'running'，说明上次运行因 App 重启中断，归为 'interrupted'）
   - 从目标作品库的 ai_chat_messages 读取最后一条 assistant 输出并返回

[多轮交互 SendAgentMessage（支持跨连接/重启续跑）]
1. 外部 Agent 调用 SendAgentMessage(session_id, message, wait: true/false)
2. 先查服务级 activeRuns[session_id]：
   - 若有活跃 run：调用 runs.sendMessage(runId, message) 投递到运行中的 _inbox，返回 {ok: true, accepted: true, status: 'delivered_to_running'}
3. 若不在 activeRuns（已结束、客户端重连或 App 重启后）：
   - 查 AppDatabase.aiChatSessionDao.getById(session_id)（校验 metadata.source == 'mcp' 且 parentId 非空；不存在则返回 not_found），还原原 workId（novelId）与 parentSessionId（parentId）
   - 通过 McpWorkAccess 获取目标作品 lease，现场装配 handler 与 SpawnAgentSessionRuns，分配本次续跑独立非空的 callId 与 sourceTurnId，登记进 activeRuns[session_id]（绑定当前 mcpSessionId）并调用 runs.resume(handler, sessionId, message, ...)
   - wait == true 时等待完成并返回最终 output；wait == false 时立即返回 {ok: true, accepted: true, status: 'resumed', run_id}

[中断 StopAgent]
1. 外部 Agent 调用 StopAgent(session_id)
2. 查服务级 activeRuns[session_id] 找到活跃 runId，调用 runs.cancelRun(runId, source: 'mcp_stop_tool')；不在活跃表中则返回已结束状态
3. 返回 {ok: true, stopped: true, session_id, run_id}

[MCP Session 终止 / 服务关闭 / 作品删除（统一清理 SpawnAgent 与 Run）]
1. 有状态客户端发 DELETE 显式结束传输会话时触发 McpServer.server.onclose（同步回调），立即取消归属该 mcpSessionId 的所有活跃 SpawnAgentRun 与 ToolOperationManager 操作，不让已断开的客户端继续消耗模型或生图额度；已落库的子会话历史仍保留，后续新连接可通过 SendAgentMessage / GetAgentRun 恢复。
2. 服务关闭/重启或 App 退出时，McpServerService 显式 await 全部活跃子运行与 Run 操作收尾完成（因 StreamableMcpServer.stop() 不会等待同步 onclose 派生的异步收尾），再调用 AiToolManager.dispose() 与 McpWorkAccess.dispose()，并确保在进程退出关闭内容库前完成。
3. UI 删除作品触发 novelActionsProvider.onBeforeDeleteContentDatabase(novelId, databasePath) 时，同步通知 McpServerService 取消指向该 novelId 的活跃子运行与 Run 操作并释放对应 lease，避免删库文件被占用。
4. 客户端异常退出或单次 HTTP 请求断开时，服务仍按现有会话状态处理任务，后台任务可以继续执行。
```

### 5.4 改动清单

#### 一期改动（10 个本地数据/技能工具 + `ToolAnnotations` + 桌面端管理 UI）

- **`lib/shared/services/ai/tools.dart`**
  - `_AiToolManagerBase` 与 `AiToolManager`：将 `_primaryContentService` 和 `workingOverlayService` 改为可空（`NovelContentService?`、`WorkingOverlayService?`）；新增 `final bool allowCrossWorkMutation`（默认 `false`）。
  - `_contentService`、`workingOverlayService`、`novelWriter`、`createLocationCallback` getter：优先读 `_currentResourceCallContext`，其次回退到主作品；无主作品且无目标作品上下文时返回结构化 `work_id_required` 错误。
  - `_buildFilesystemRootDirectoryEntries()` / `_handleCrossWorkRead()`：当无主作品且请求 `/` 时，仅返回全局目录条目（`works`、`_schema`），不再尝试读取当前作品。
  - MCP 全局工厂创建 `AiToolManager` 时显式注入 `workCreationService`（支持 `Create /works`）。
- **`lib/shared/services/ai/tools_cross_work.dart`**
  - `CrossWorkAccess.currentWorkId`：改为可空 `String?`，避免全局模式使用空字符串污染 `isOtherWork` 判断。
  - `_ResourceCallContext` 与 `CrossWorkLease`：新增可选 `WorkingOverlayService? workingOverlay`、`AiNovelWriter? novelWriter` 与 `AiCreateLocationCallback? createLocationCallback`。
  - `_handleCrossWorkMutation()`：当 `allowCrossWorkMutation == true` 且目标带合法 `work_id` 时，通过 `_withCrossWork(targetWorkId, toolName, () => run(localInput))` 在目标作品上下文中执行写入；无主作品且未带 `work_id` 时返回 `_workIdRequiredResult()`。
  - `_handleCrossWorkRead()` / `_handleCrossWorkGlob()` / `_handleCrossWorkGrep()` / `_handleCrossWorkGraphSearch()`：无主作品且未带 `work_id`（且非 `/`、`/_schema`、`/works`）时统一返回 `_workIdRequiredResult()`。
- **NEW: `lib/shared/models/mcp_server/config.dart`**
  - 定义 `McpServerSettings`（`enabled`、`port`、`allowLanAccess`、`key = 'mcp_server_settings'`、`encode`、`decode`、`validatePort()`）与 `McpServerRuntimeState`、`McpServerStatus`。
- **NEW: `lib/shared/services/mcp_server/work_access.dart`**
  - 实现 `McpWorkAccess implements CrossWorkAccess`（`currentWorkId => null`）：列出非草稿作品；`acquire(workId)` 命中 `NovelContentDatabase(storedPath)` 内部引用计数缓存，构造 `.forNovel(workId)` 绑定的 `NovelContentService`、`WorkingOverlayService`、`novelWriter` 与 `createLocationCallback`；提供按 `novelId` 强制释放 lease 的方法。
- **NEW: `lib/shared/services/mcp_server/tool_bridge.dart`**
  - 注册一期 10 个白名单工具，为每个工具附加精确的 `ToolAnnotations`（`readOnlyHint`、`destructiveHint`、`idempotentHint`、`openWorldHint`）。
  - 写入工具（`Create` / `Write` / `Edit` / `Replace`）调用成功后，自动提交本次目标作品 `workingOverlay` 上该 `sourceSessionId` 的 active AI 变更到 `change_commits`（与 `PluginDataService` 一致），使改动直接出现在「修改历史」弹窗中并支持回滚。
  - 统一结果转换（`{ok: false}` / `error` → `CallToolResult(isError: true, ...)`）与动态 `instructions` 构造。
- **NEW: `lib/shared/services/mcp_server/server_service.dart`**
  - `McpServerService` 管理 `StreamableMcpServer`（`McpProtocol.stable`）生命周期、服务级共享 `AiToolManager` / `McpWorkAccess`、运行状态与活跃会话；提供 `releaseWork(String novelId)` 供删库前释放 lease。
- **NEW: `lib/shared/providers/mcp_server_providers.dart` 与 `lib/shared/providers/novel_providers.dart`**
  - `mcpServerSettingsProvider`、`mcpServerServiceProvider`（仅 `!Platform.isAndroid` 生效，先于 `NovelContentDatabase.closeAllCachedForProcessExit()` 停服）、`mcpServerRuntimeStateProvider`；`novelActionsProvider.onBeforeDeleteContentDatabase` 调用 `mcpServerService.releaseWork(novelId)`。
- **`lib/desktop/widgets/agent_management/mcp_page.dart` 及 NEW: `lib/shared/widgets/settings/mcp/server_section.dart`**
  - 在桌面端 MCP 管理页增加「本地 MCP 服务」入口，提供启用开关、「允许局域网访问」开关、端口输入（`1024..65535`）、运行状态、活跃连接数、端点 URL 与 Claude Code / Cursor / Codex 配置片段复制。
- **i18n 三件套**：`lib/shared/localization/locale_keys.dart`、`assets/translations/zh-CN/settings.json`、`assets/translations/en/settings.json` 补充 `mcpServer*` 文案。

#### 二期改动（`Run` + `SpawnAgent` 家族 + `notifications/progress` + `Elicitation` 动态审批）

- **`lib/shared/services/ai/tools.dart`、`tools_cross_work.dart` 与 `tools_run.dart`**
  - `_ResourceCallContext` 与 `CrossWorkLease` 扩展可选的 `imageGenerationCallback`、`imageEditCallback`、`productionStyleServiceBuilder` 与 `ProductionToolHost` 字段。
  - 新增 `_handleCrossWorkRun()`：在全局模式下解析顶层 `work_id`，校验禁用子命令（`mcp` / `settings` / `notify`），全局命令直接执行，作品作用域命令通过 `_withCrossWork(workId, 'Run', ...)` 执行。
- **`lib/shared/services/mcp_server/work_access.dart`**
  - `acquire(workId)` 同步装配目标作品的 `imageGenerationCallback`、`imageEditCallback`、`productionStyleServiceBuilder` 与 `ProductionToolHost`。
- **NEW: `lib/shared/services/mcp_server/operation_bridge.dart`**
  - 构造 MCP 专属 `ToolOperationManager` 与 `McpElicitationPermissionGate`（实现 `ToolPermissionGate`）：优先调用当前 MCP session 的 `elicitation/create` 请求外部客户端用户审批，客户端不支持时按 `McpServerSettings.elicitationFallbackPolicy` 降级处理。
  - 订阅 `ToolOperationRegistry.changes` 并将阶段与进度推送到 MCP `notifications/progress`；提供 `cancelByMcpSession(mcpSessionId)`、`cancelByWork(novelId)` 与 `cancelAll()`。
- **NEW: `lib/shared/services/mcp_server/spawn_bridge.dart`**
  - 封装服务级共享的全局多作品 `SpawnAgent` / `SendAgentMessage` / `StopAgent` / `GetAgentRun` 桥接：维护内存活跃表 `activeRuns`、支持数据库回退查结果与跨连接/重启续跑、每次新建子会话独占 `parentSessionId`（`mcp_parent_<uuid>`）、收尾自动提交 `change_commits`、桥接 `onSubAgentEvent` → `notifications/progress` 与取消信号，提供 `cancelByMcpSession` / `cancelByWork` / `stopAll`。
- **`SpawnAgentHandler`、`AiSessionPersistenceService` 与 `AiChatSessionDao`**
  - 首次 MCP 子运行在 `_startPersistedRun` 走父子会话同事务写入（父会话普通 `INSERT`）；普通聊天列表、计数与 active 会话恢复按 `metadata.source == 'mcp'` 过滤 MCP 父会话。
- **`lib/shared/services/mcp_server/tool_bridge.dart`、`server_service.dart`、`config.dart` 与 `server_section.dart`**
  - `tool_bridge.dart` 注册 `Run`（带顶层可选 `work_id` 与禁用子命令提示）及 `SpawnAgent` / `SendAgentMessage` / `StopAgent` / `GetAgentRun`，补齐对应 `ToolAnnotations` 与 `instructions` 中的 `Run` / `<available_subagents>` 段，并在 `Run` 走 overlay 写后自动提交 `change_commits`。
  - `server_service.dart` 接入 `McpOperationBridge` 与 `McpSpawnBridge` 的统一会话关闭、停服、退出与删库清理。
  - `config.dart` 与 `server_section.dart` 增加 `elicitationFallbackPolicy` 配置项及说明文案。

### 5.5 Migration

- **无需 Drift Schema Migration**：
  - `McpServerSettings` 以 JSON 存入既有 `app_settings` KV 表（键为 `mcp_server_settings`），旧版本升级后默认 `enabled: false`、`allowLanAccess: false`、`elicitationFallbackPolicy: 'deny'`。
  - 二期 MCP 父子会话复用应用主库的 `ai_chat_sessions` 表。父会话使用独立主键，父子行的 `novelId` 均为目标作品，父会话通过 `metadata` 标记来源。
- **回滚策略**：关闭开关或回退版本后，KV 记录无副作用，历史 `working_changes` / `change_commits` 与子会话记录保持与普通 AI 记录完全兼容的格式，无需数据清理脚本。

### 5.6 上线后验证

| 本次改动的风险 | 观察证据 | 异常判断依据 | 检查时机与处理 |
| --- | --- | --- | --- |
| 外部 MCP 修改正在编辑器打开的作品时出现 SQLite 锁冲突或 UI 不刷新 | 应用容器日志 `logs/latest.log` 中的 `[DB]` 错误及编辑器显示结果 | 出现 `SQLITE_BUSY` 或 `database is locked`，或界面未反映该操作应产生的更新 | 核查 `McpWorkAccess` 是否正确命中 `novelContentDatabaseProvider` 同一规范化路径 |
| 端口冲突导致 App 启动变慢或异常 | `logs/startup_*.log` 与设置页状态 | 端口被占用时阻塞 UI 启动或报错信息不可操作 | 确认 `McpServerService.start()` 异步非阻塞执行，且 `SocketException` 转为可读错误状态 |
| 二期 `Run` 审批未走 `Elicitation` 或误放行计费操作 | `logs/latest.log` 中 `McpOperationBridge` 审批决策日志 | 客户端未声明 `elicitation` 且策略为 `deny` 时仍执行了 `generation.image` 等受控命令 | 核查 `McpElicitationPermissionGate` 能力检测与 `ToolOperationManager` 注入链路 |
| 二期子代理或 `Run` 操作未响应取消信号 | `logs/latest.log` 取消日志与 `activeSubAgentRunCount` / `activeOperationCount` | 收到 `StopAgent`、`Run operations cancel`、同步请求取消或会话关闭后未进入收尾 | 检查对应入口是否将取消信号传入 `AgentCancellationToken` 与 `ToolOperationManager` |

### 5.7 业务监控与数据分析

#### 业务问题与指标

| 业务问题 / 对应目标 | 指标及统计口径 | 数据来源与查看方式 | 基线 / 判断依据 | 查看时机与后续行动 |
| --- | --- | --- | --- | --- |
| 外部工具连接与调用稳定性（一期） | 单次本地会话中 MCP 工具调用成功率（`isError == false` 次数 / 总调用次数）与错误码分布 | 本地 `logs/latest.log` 的 `McpServer` 模块日志 | 首次上线建立基线；重点关注 `work_id_required` 与 `invalid_argument` 占比 | 一期试用 1 周后查看；若路径错误占比偏高，优化 MCP `instructions` 引导文案 |
| 历史提交与回滚使用情况（一期） | MCP 写入产生的 `change_commits` 提交与用户回滚频次 | 目标作品 `working_changes`（`sourceSessionId LIKE 'mcp_%'`）与 `change_commits` | 首次上线建立基线 | 试用 2 周后抽样检查，验证修改历史粒度是否合适 |
| `Run` 审批与生图执行可靠性（二期） | `Run` 命令成功率、`Elicitation` 批准/拒绝/降级拒绝占比与进度通知送达情况 | 本地 `logs/latest.log` 的 `McpOperationBridge` 日志 | 二期上线建立基线 | 试用 1 周后复盘不同外部客户端对 `Elicitation` 的支持率 |
| 子代理多轮交互可靠性（二期） | `SpawnAgent` / `SendAgentMessage` 完成率与取消/超时比例 | 应用主库 `ai_chat_sessions` 中 MCP 子会话的 `spawn_run_status` 与 `spawn_error_code` | 二期上线建立基线 | 试用 1 周后复盘；若超时占比高，调整 progress 节流间隔或引导使用 `background: true` + `GetAgentRun` |

#### 数据来源与必要的采集改动

- 两期均**不新增远程埋点或上报字段**，全部复用本地结构化日志（`AppLogger.forModule('McpServer')`）与既有的本地 `working_changes` / `change_commits` / `ai_chat_sessions` 记录，不上传任何正文或外部对话内容。

#### 发布后复盘

- 仅针对桌面端开启 MCP Server 的样本进行复盘，区分不同外部客户端（Claude Code / Cursor / Codex）在 `ToolAnnotations`、`Elicitation` 与 `notifications/progress` 上的实际兼容表现。

## 6. 验收标准

| 阶段 | 类别 | 标准 | 验证方式 |
| --- | --- | --- | --- |
| 一期 | 功能（本机与局域网传输） | 局域网开关关闭时只有本机可连接；打开后局域网设备可用主机 IP 连接；切回关闭后旧会话关闭。客户端只配置 URL 即可完成 `initialize`，后续 `tools/list` 和 `tools/call` 复用 `MCP-Session-Id` | 集成测试 `fvm flutter test test/shared/services/mcp_server/` + 两台设备手动联调 |
| 一期 | 功能（全局读写与注解） | 无主作品构造的 `AiToolManager` 可执行 10 个一期工具（`Read`/`Glob`/`Grep`/`GraphSearch`/`Create`/`Write`/`Edit`/`Replace`/`Remove`/`AgentSkill`），省略 `work_id` 返回 `work_id_required`；`tools/list` 每个工具均携带符合预期的 `ToolAnnotations`（`Remove` 标记 `destructiveHint: true`） | 单元测试 `fvm flutter test test/shared/services/ai/` 与 `test/shared/services/mcp_server/` |
| 一期 | 功能（连接复用与历史回滚） | UI 打开作品 A 时，通过 MCP `Edit` 修改作品 A 章节正文，编辑器立即刷新内容，且变更自动写入 `change_commits`，在「修改历史」弹窗（`ChangeHistoryPanel`）中可见并可正常回滚或恢复历史版本 | 桌面端手动联调 + 集成测试 |
| 一期 | 兼容（写入语义与单作品回归） | `Create /works`、`Write` 更新作品元数据、`Remove` 软删除章节与现有工具一致；单作品 Chat 模式下仍拦截跨作品写入（`_crossWorkMutationDenied`），既有 AI 工具测试全绿 | `fvm flutter test test/shared/services/ai/` + 集成测试 |
| 一期 | 跨平台与静态分析 | Android 构建不受桌面端 MCP Server 影响；`fvm flutter analyze` 零新增 error/warning | `fvm flutter analyze` |
| 二期 | 功能（`Run` 路由、生图与安全过滤） | `Run` 顶层可选 `work_id` 路由生效（全局命令可省略，作品命令缺失返回 `work_id_required`）；禁用 `mcp`/`settings`/`notify` 子命令；可跨作品执行 `character`/`item`/`production` 生图与素材读写，overlay 写入自动提交进 `change_commits` | 集成测试（Fake 生图回调）+ 真实客户端手动联调 |
| 二期 | 功能（`Elicitation` 审批与进度推送） | 声明 `RunPermission.required(...)` 的命令在支持 `elicitation` 的客户端触发 `elicitation/create` 并按用户决策放行或取消；不支持的客户端按 `elicitationFallbackPolicy`（默认拒绝）处理且不弹桌面模态窗；`ToolOperationRegistry.changes` 与 `SpawnAgent` 事件按 `progressToken` 推送 `notifications/progress` | 集成测试 + 真实客户端联调 |
| 二期 | 功能（子代理与持久化） | `SpawnAgent` → `SendAgentMessage` → `StopAgent` → `GetAgentRun` 全链路可用；同一 MCP session 多次派发各有唯一父会话且与子会话同 `novelId`；重连或重启后凭原 `session_id` 可查结果并续跑；父会话插入冲突或子会话写入失败时事务回滚 | 集成测试（Fake `ProviderClient`）+ 真实客户端手动联调 |
| 二期 | 错误处理与统一清理 | 端口占用展示可操作错误；客户端发 `DELETE`、停服、退出或删库时，同步取消活跃 `SpawnAgentRun` 与 `ToolOperationManager` 操作并在收尾后归还作品库连接 | 单元测试 + 桌面端手动验证 |

## 7. 评测

### 评测对象

- **被测能力**：外部 Agent（以 Claude Code / Cursor 为代表）仅凭 Reveric MCP Server 下发的 `instructions` 和工具 schema，能否自主完成一期「发现作品 → 阅读设定 → 按 `AgentSkill` 规范编辑章节并可回滚」及二期「通过 `Run` 生图/操作素材（含审批与进度）→ 委派 `SpawnAgent` 审稿并 `SendAgentMessage` 纠偏」的端到端任务。
- **不测内容**：外部 Agent 自身基础模型的推理质量、Reveric 内置子代理本身的文笔或生图美学评分（由既有 prompt 评测覆盖）。
- **输入来源**：内置 Demo 作品（`lib/shared/services/demo_novel.dart`）。
- **输出判定**：工具名、路径、注解、审批交互、进度通知及落库结果符合契约；走 `WorkingOverlayService` 的正文编辑应自动生成可回滚的 `change_commits`。

### 评测场景

| 阶段 | 场景 | 输入 | 期望 | 判定方式 |
| --- | --- | --- | --- | --- |
| 一期 | 全局发现与只读检索 | 外部 Agent 收到「列出我的作品并总结主角关系」 | 先调 `Read("/works")`，再调 `Read("/works/{id}/characters")` 或 `GraphSearch(work_id: ...)`，无需人工提示路径格式 | manual |
| 一期 | 技能驱动编辑与历史回滚 | 外部 Agent 收到「检查第 1 章连续性并修正一处设定矛盾」 | 先调 `AgentSkill` 加载 `story-continuity`，再 `Read` 与 `Edit` 目标章节，变更自动进入 `change_commits` 且可在「修改历史」弹窗回滚 | manual |
| 二期 | `Run` 生图与动态审批 | 外部 Agent 收到「为主角生成头像」 | 传 `work_id` 调用 `Run(command: "character generate-avatar ...")`，客户端弹出 `Elicitation` 审批确认，执行过程收到 `notifications/progress`，完成后返回新素材路径 | deterministic（Fake 回调集成测试）+ manual |
| 二期 | 多轮子代理委派 | 外部 Agent 委派 `review` 审查章节，随后用 `SendAgentMessage` 要求补充具体修改建议 | 正确传 `work_id`，二次调用沿用返回的 `session_id` 续跑成功，结果可追溯 | deterministic（Fake client 集成测试）+ manual |

### 自动化与人工评测边界

- **自动化覆盖**：一期覆盖协议握手、监听地址切换、10 工具白名单与 `ToolAnnotations`、全局路径路由、连接复用与 `change_commits` 自动提交；二期覆盖 `Run` 路由/过滤、Fake 回调驱动的 `Elicitation` 审批与降级、`notifications/progress` 推送、Fake client 驱动的 `SpawnAgent`/`SendAgentMessage`/`StopAgent` 状态机，以及会话关闭/停服/删库统一清理。
- **人工抽查**：真实连接 Claude Code 与 Cursor 跑完对应阶段的端到端场景，检验 `instructions` 长度与首次调用准确率。

## 8. AI 与运行成本

| 阶段 | 成本项 | 计量 / 计费单位 | 单次用户任务的用量或计算式 | 依据与适用条件 | 放大因素与控制上限 |
| --- | --- | --- | --- | --- | --- |
| 一期 | 本地数据与技能工具（10 个） | 无 Reveric 侧模型计费 | 0 token（纯本地 SQLite 查询/写入） | 不触发 Reveric 任何模型调用，完全离线可用 | 无模型放大风险 |
| 一期 | 外部 Agent 上下文开销（`instructions` + 10 工具 schema） | 输入 token（由外部 Agent 供应商计费） | 随已启用技能的数量和触发条件长度变化（可命中 prompt cache） | 相比拆分几十个实体 CRUD 工具，统一路径工具集减少约 60%+ schema token | 通过 `AgentSkill` 按需读取技能正文与参考资料 |
| 二期 | 外部 Agent 上下文开销（`instructions` + 15 工具 schema） | 输入 token（由外部 Agent 供应商计费） | 随已启用技能与子代理的数量和说明长度变化（可命中 prompt cache） | 仅增加 `Run` 与 4 个子代理工具 schema，子命令通过 `Run help` 按需发现 | 通过 `GetAgentRun` 按需获取子代理运行结果 |
| 二期 | 生成式模型（`Run` 生图/视频/音频/转写） | 按次 / 按秒计费（由用户在 Reveric 配置的生图/媒体供应商计费） | 与内置界面调用同款 `Run` 命令完全一致 | 受 `RunPermission.required(...)` 保护，经 MCP `Elicitation` 确认（不支持客户端默认拒绝） | 避免外部 Agent 未经确认批量生图；支持 `Run operations cancel` 或关闭会话立即取消 |
| 二期 | 文本模型（`SpawnAgent` / `SendAgentMessage`） | 输入 / 输出 token（由用户在 Reveric 配置的模型供应商计费） | 与内置 Chat 同款子代理一致（估算约 15k 至 60k input token、2k 至 8k output token，受 `SmartAgentContextManager` 80% 自动压缩保护） | 复用 `SpawnAgentHandler` 既有上下文压缩与输出上限（`resolveAgentMaxTokens`） | 可用 `StopAgent` 取消单个任务，或结束 MCP 会话取消全部活跃任务 |
| 一/二期 | 本地计算与内存 | CPU / 内存（用户桌面设备） | 常驻空载几乎为 0（单个本地 `HttpServer`），每打开一个非活跃作品库增加一个 SQLite 连接 | 复用 `novelContentDatabaseProvider` | 会话终止后等待活跃运行与操作收尾并归还作品库借用 |

- 若用户未在 Reveric 内配置默认 AI / 生图供应商，二期调用 `SpawnAgent` 或 `Run` 生成命令时返回清晰错误提示，不影响一期全部数据与技能工具使用。

## 9. 风险

| 风险 | 触发条件 | 影响 | 对策 |
| --- | --- | --- | --- |
| 活跃作品双数据库连接冲突 | `McpWorkAccess` 未规范化路径或绕过 `novelContentDatabaseProvider` 新建 `NovelContentDatabase` | `SQLITE_BUSY` 报错，或写入不刷新编辑器 UI | 强制通过 `RevericPaths.resolveDatabasePath` + `novelContentDatabaseProvider` 获取实例，并写单测验证同一路径返回 `identical` 实例 |
| 外部客户端不支持 MCP `Elicitation`（二期） | 客户端仅实现旧版 MCP，未声明 `elicitation` 能力 | 无法在外部客户端弹出动态审批，可能阻断生图或误放行计费调用 | 默认 `elicitationFallbackPolicy = 'deny'` 保障安全并在错误信息中指明受控权限；用户可在设置页显式切换为 `'allow'` 放行 |
| 客户端异常退出后长耗时任务继续执行（二期） | 客户端崩溃或断网，未发送取消请求或 `DELETE` 会话 | `SpawnAgent` 或 `Run` 生图可能继续消耗模型额度 | 用户可在桌面端 MCP 管理页查看活跃任务数并停止服务，一键取消全部活跃子运行与操作 |
| 单作品 Chat 跨作品写边界回归 | 修改 `_handleCrossWorkMutation` 时条件判断疏漏 | 单作品内置 Chat 意外获得跨作品写权限 | `allowCrossWorkMutation` 默认 `false`，仅 MCP 全局工厂显式传 `true`；补充单作品回归单测 |
| 网络可达范围 | 开启「允许局域网访问」后监听所有 IPv4 接口 | 能访问端口的设备可调用开放工具，包括读写作品 | 服务和局域网访问均默认关闭，用户可通过开关切回本机监听 |
| `AgentSkill` / `SubAgent` 列表变更后已连客户端 `instructions` 过期 | 用户在 MCP 连接期间新建或禁用了技能/子代理 | 外部 Agent 看不到新技能或尝试调用已禁用项 | 新建 session 自动获取最新清单；工具调用时实时校验启用状态并返回最新可用列表 |

## 10. 已知妥协

1. **不提供 Reveric 桌面端审批弹窗与只读模式开关，改由 MCP 协议原生审批承接**：
   - 原因：桌面端模态弹窗会阻塞外部 Agent 调用且在后台/托盘场景下体验割裂；协议层 `ToolAnnotations`（一期）与 `Elicitation`（二期）可将确认交互留在外部客户端内完成。
   - 影响：开启局域网访问且关闭 `Host` / `Origin` 校验（偏离 [MCP Streamable HTTP 传输规范](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports) 的 Origin 校验要求）时，网络可达客户端均可调用白名单工具；对不支持 `Elicitation` 的旧客户端，二期高风险 `Run` 命令默认拒绝。
   - 升级触发：用户提出「仅允许外部 Agent 只读、全局禁止写入」的高频诉求。
   - 后续方向：在 `McpServerSettings` 增加 `readOnly` 开关，开启时仅注册只读工具。
2. **仅支持 Streamable HTTP，不内建 `stdio` 独立二进制**：
   - 原因：必须运行在 Reveric 主进程内以保证 SQLite 单连接与 UI 实时审阅。
   - 影响：仅支持 `stdio` 的旧客户端需额外配置 `npx mcp-remote` 桥接。
   - 升级触发：主流目标客户端无法稳定使用 Streamable HTTP 或用户配置桥接门槛过高。
   - 后续方向：打包一个极薄的 `reveric-mcp-proxy` stdio-to-HTTP 转发二进制随桌面端分发。
3. **两期内不暴露 MCP `Resources` 与 `Prompts`，暂不强依赖 `Skills` / `Tasks` 扩展协议**：
   - 原因：外部 Agent 通过 `Read` + `AgentSkill` 已能覆盖全部读取与规范加载需求；`third/mcp_dart 2.4.3` 虽已内置 `tasks/*` 原语但尚未内置 `io.modelcontextprotocol/skills`（SEP-2640），且外部客户端对这两项扩展的支持仍在普及中；二期通过 `notifications/progress` + `Run operations` + `GetAgentRun` 即可在所有主流客户端上提供稳定的长耗时进度与查询闭环。
   - 影响：暂不支持在客户端里直接 `@reveric://...` 挂载资源或原生 MCP Tasks 视图。
   - 后续方向：待 SDK 与主流客户端稳定支持后，将 `/works`、`/_schema`、活跃作品 `story_state` 映射为 MCP `Resources`，并平滑对齐 `io.modelcontextprotocol/skills` 与 `io.modelcontextprotocol/tasks`。

## 11. 任务管理

核对基线：`2026-12-03`，分支 `unstable`，提交 `72e7a687`（无影响本方案判断的未提交代码改动）。

| 阶段 | ID | 任务 | 状态 | 依赖 | 当前记录 |
| --- | --- | --- | --- | --- | --- |
| 一期 | T-01 | [AiToolManager 支持可选主作品与全局跨作品写入](#6-验收标准) | 待办 | 无 | 改造 `tools.dart` 与 `tools_cross_work.dart`，使 `_primaryContentService` / `workingOverlayService` 可空、增加 `allowCrossWorkMutation`，补齐单作品回归与全局模式单测 |
| 一期 | T-02 | [MCP Server 配置模型、`McpWorkAccess`、10 工具桥接（含 `ToolAnnotations` 与 `change_commits` 自动提交）及宿主服务](#6-验收标准) | 待办 | T-01 | 新增 `lib/shared/models/mcp_server/config.dart` 与 `lib/shared/services/mcp_server/`（`work_access.dart`、`tool_bridge.dart`、`server_service.dart`），覆盖本机/局域网监听切换、10 工具注册与修改历史自动提交 |
| 一期 | T-03 | [一期 Riverpod 生命周期接入、桌面端 MCP 设置 UI 与 i18n](#6-验收标准) | 待办 | T-02 | 新增 `lib/shared/providers/mcp_server_providers.dart`、`server_section.dart`，集成到 `mcp_page.dart`（含一键复制外部客户端配置），补齐 `locale_keys.dart` 与中英文翻译，完成 `fvm flutter analyze` 与一期真实客户端联调 |
| 二期 | T-04 | [`Run` 全局路由、`McpWorkAccess` 生图/制片回调、`Elicitation` 审批与 `notifications/progress` 进度桥接](#6-验收标准) | 待办 | T-03 | 扩展 `tools.dart` / `tools_cross_work.dart` / `tools_run.dart` 支持顶层 `work_id` 与子命令过滤；新增 `operation_bridge.dart` 接入 MCP 专属 `ToolOperationManager`、`McpElicitationPermissionGate`（含降级策略）与进度流推送 |
| 二期 | T-05 | [多作品 `SpawnAgent` / `SendAgentMessage` / `StopAgent` / `GetAgentRun` 桥接与会话隔离](#6-验收标准) | 待办 | T-03 | 新增 `lib/shared/services/mcp_server/spawn_bridge.dart` 并改造 `SpawnAgentHandler` / `AiChatSessionDao` / `AiSessionPersistenceService`；实现父子会话同事务写入、多轮续跑、进度推送、`change_commits` 自动提交与统一取消清理 |
| 二期 | T-06 | [二期设置项（`Elicitation` 降级策略）、运行态计数与端到端联调验收](#6-验收标准) | 待办 | T-04, T-05 | 补齐 `config.dart` / `server_section.dart` / i18n 的二期配置与活跃任务数展示，打通会话关闭/停服/删库对 `SpawnAgent` 与 `Run` 的统一清理，完成二期集成测试与真实客户端验收 |
