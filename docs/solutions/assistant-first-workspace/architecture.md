# 架构、数据归属和迁移

[方案总览](README.md) · [A 统一 Chat Session](phase-a.md) · [B 对话与导航](phase-b.md) · [D 任务委派](phase-d.md) · [验收清单](verification.md)

P0 调研基线为 `f205b3be`。产品术语沿用[术语表](../../../GLOSSARY.md)。下文标为“建议”的结构和拆分供实施评审，尚未修改数据库、工具契约或客户端。

## 统一会话架构

[阶段 A](phase-a.md) 先统一会话身份、消息存储接口和执行链。本地小幻、微信助理和作品普通对话都用 `AiChatSessions` 和 `mode = chat`。作用域决定能否直接使用作品环境，模式决定交互方式，渠道决定可接收的输入和结果范围。三者独立判断。

| 对话 | AiChatSessions.id | novelId | 消息表 | 执行环境 |
| --- | --- | --- | --- | --- |
| 本地小幻默认对话 | 固定 `revi` | `''` | 应用库 AiChatMessages | GlobalContext，本地入口 |
| 本地专题对话 | 每条独立生成 | `''` | 应用库 AiChatMessages | GlobalContext，本地入口 |
| 微信助理对话 | 每个微信地址独立生成并绑定 | `''` | 应用库 AiChatMessages | GlobalContext，微信入口 |
| 作品对话，包括由微信创建的作品对话 | 沿用作品会话 ID | 真实作品 ID | 对应作品库 AiChatMessages | WorkContext，使用该作品的模型、工具和审批 |

### 身份与渠道

- `novelId` 保持非空约束。全局会话显式写入空字符串，按该值派生作用域，不增加 scope 列、虚拟作品或 assistant 模式。字符串 `'0'`、纯空白和缺失参数都不能代替全局标识。
- 业务入口显式构造全局或作品目标。全局引用带来源与会话 ID，作品引用继续使用含有效 WorkRef 的 SessionRef。先查会话元数据并核对归属、删除状态和渠道授权，再选择运行环境。作品找不到或 ID 为空时拒绝请求，保留[已有空 ID 回归](../../../test/shared/services/ai/chat_turn_runner_characterization_test.dart)。
- 本地默认对话直接以 `defaultReviSessionId = 'revi'` 作为 [AiChatSessions](../../../lib/shared/database/app_database.dart) 主键。常量集中定义在[会话 ID 模型](../../../lib/shared/models/ai_chat_session_id.dart)。本地无需默认入口映射、`isDefault` 列或单独保存默认 ID。显示名称与 ID 独立，专题同名也不获得默认对话身份。
- 首次打开时按主键查找，缺失时才创建。并发创建由主键保证唯一，遇到重复键后读回并核对本地全局归属，不能覆盖已有模型、消息或时间戳。若保留 ID 已被其他类型会话占用，明确报错并保留原记录。跨来源访问用 `SourceRef + sessionId` 区分各自的 `revi`。
- 微信按 `(channelType, chatId)` 查找或新建独立的全局会话，在同一应用库事务内保存绑定。重连与订阅恢复复用该绑定。即使微信地址文本恰为 `revi`，也不能绑定或回退到本地默认对话。列表、历史、工具和通知均校验渠道归属。
- 作品模式、专家子对话及原有父子关系保持原样。作品任务只允许指向有真实作品归属的普通顶层 chat。全局对话即使正在查看某作品，也不会自动成为它的作品对话。

### 主助手系统提示词

[作品 Chat 模板](../../../assets/prompts/agent/orchestrator.md)目前通过[提示词装配](../../../lib/shared/services/ai/prompts/use_cases/chat_prompt_use_case.dart)分别注入 Identity 与 Soul。[现有默认 Identity](../../../lib/shared/models/app_settings_aggregate_data.dart)含有「名称：Reveric」，[微信助理模板](../../../assets/prompts/agent/assistant.md)则有独立的渠道指令。

阶段 A 将主助手的固定自称「小幻（Revi）」放入两种执行环境共用的系统指令。产品名 Reveric、默认会话主键 `revi`、用户姓名和对话标题均不充当助手名称。专家和角色扮演模板不注入主助手的固定自称。

- 移除 Identity 的默认值、设置字段、读写入口、`identityPrompt` 参数和 `fragment_identity` 模板插槽。旧设置中即使包含 `identity` 键也忽略，不解析内容、不迁移、不专门删除。
- 保留现有 `soul` 存储键、默认值和自定义内容。每次构造主助手系统提示词时只装配一次[协作偏好](conversations.md#助手名称与协作偏好)，不从旧 Identity 补值。保存和重置仅作用于 Soul。
- 全局与作品环境分别提供职责和工具约束，微信仍可要求简短回复。偏好不覆盖固定名称、渠道限制或审批规则。

### 存储与执行

1. 在两类数据库复用[消息表定义](../../../lib/shared/database/novel_content_database.dart)及消息模型。现有[消息 DAO](../../../lib/shared/database/novel_content_daos/ai_chat_message_dao.dart)绑定作品库，需将数据库访问与公共编解码、顺序、压缩和监听逻辑分开。[持久化服务](../../../lib/shared/services/ai/session_persistence.dart)按会话归属选择库，读写失败不能换库重试。选中的作品会话仍保存在对应作品库。
2. [会话文件](../../../lib/shared/services/ai/files/session_files.dart)当前依赖作品目录。全局附件使用独立于作品的应用文件区域，按全局会话隔离。不得把空 ID 拼入作品路径。[清理扫描](../../../lib/shared/services/storage_cleanup_service.dart)、最近作品会话和工具检索分别限定作用域，核对记录与附件归属。
3. [统一执行器](../../../lib/shared/services/ai/chat_turn_runner.dart)共享模型请求、流式事件、队列、重试、停止、压缩和用量记录。GlobalContext 无需 Novel 或作品库路径，按渠道装配小幻提示词与允许的全局工具。WorkContext 继续装配真实作品、规则、技能、变更历史和写入能力。跨作品读取逐次验证目标，创作写入仍需委派。
4. 两种环境复用 [ChatSessionController](../../../lib/shared/services/ai/chat_session_controller.dart)、[运行态](../../../lib/shared/providers/ai_providers.dart)和[消息渲染](../../../lib/shared/widgets/ai/chat/chat_message_view.dart)。页面负责输入与展示。微信只负责渠道识别、收发与授权边界。全局会话的选模、草稿与上下文均按自己的会话 ID 隔离。

### 连续上下文与缓存

各会话独立保留按时间排列的完整记录和当前有效的模型上下文。日常保持请求前缀稳定，按需搜索历史，任务执行细节留在作品会话。首版不自动创建内部话题，也不逐轮调用分类模型。[清空与压缩](context-engineering.md#清空与压缩)按会话持久化边界，恢复时先应用清空再读取有效压缩摘要。[定时主动压缩](context-engineering.md#定时主动压缩)在会话空闲时调度，与手动压缩、阈值压缩共用执行与提交逻辑。

## 核心边界

- 用 [WorkRef](../../../lib/shared/models/work_ref.dart) 和条目 ID 定位内容。本地默认对话在每个资料库内按主键 `revi` 唯一。引用作品 A 不授予写入 A 的权限。作品对话用 `SessionRef` 标识，任务沿用其身份，不复制聊天历史或维护第二套运行状态。
- 委派时先记录原始请求、来源对话和目标作品对话，再用 `SessionCommands.submit` 提交。计划扩展[输入回执](../../../lib/shared/services/ai/session_input.dart)，区分已启动、已插入和待执行的输入，按实际执行轮次关联来源。用 `SessionQueries.watchRuntime` 观察状态，按事件 ID 去重，每轮结果对每个参与来源只交付一次。不能仅凭作品对话 ID 转发以后每轮的回复。
- 小幻对话间的显式转发参考微信 [`sendToJob`](../../../lib/shared/providers/remote_bridge_providers.dart) 的忙闲处理方式，忙时调用 `Agent.steer`，空闲时开始新一轮。转发消息不创建作品委派，也不继承微信渠道权限。
- 切换编辑区域时妥善处理输入法组合和未保存内容，沿用[作品变更与历史](../../../lib/shared/services/working_overlay.dart)。小幻对话、委派关联和工作区标签放在应用库。作品对话沿用现有持久化，正文和素材仍由业务库管理，不新增偏好缓存。
- 消息卡片复用已有消息块和渲染器，保留引用 ID 和必要快照。当前状态从作品对话和业务数据读取，定位、变更和媒体操作沿用原有能力。保留现有 TODO、工具调用和专家详情，不把执行过程 UI 改造列为前置工作。
- 阶段 B 首次进入小幻时按需创建默认对话。Android 旧版三个作品库入口升级后统一落到「作品」页。

## 代码现状与复用边界

| 现有入口 | 代码中已经具备的能力 | 实施时需要处理的差异 |
| --- | --- | --- |
| [应用启动](../../../lib/main.dart)、[微信装配](../../../lib/shared/providers/remote_bridge_providers.dart)、[协调器](../../../lib/shared/services/ai/assistant/coordinator.dart) | 桌面端预热微信服务，入站消息按渠道和 chatId 找助理会话，解析模型、组装工具并回发 | 本地入口按全局 Chat 会话 ID 运行。把模型解析、客户端创建和作品查询从微信装配中提取出来，Android 和未登录微信的桌面端也能启动。保留微信收发及归属检查 |
| [原助理执行器](../../../lib/shared/services/ai/assistant/turn_runner.dart)、[工具分发](../../../lib/shared/services/ai/assistant/tool_dispatcher.dart) | 现有微信执行路径装配 Agent、历史、压缩、用量与作品工具 | 退役 AssistantTurnRunner，将全局提示词和工具接到 ChatTurnRunner，保留 AssistantToolDispatcher 的专属工具职责 |
| [后台执行](../../../lib/shared/services/ai/headless_session_turn.dart)、[会话持久化](../../../lib/shared/services/ai/session_persistence.dart) | 校验作品和模型、加载历史、预存首条消息、保活、调用 ChatTurnRunner | `startHeadlessRun(existingSessionId: …)` 仅用已有 ID 检查忙碌，仍会生成新 ID 并调用 `createActiveSession`。本地新建用 `upsertSession`，续聊按原会话加载。现有种子 ID 只含 sessionId，连续续聊必须改为逐输入分配 |
| [运行态](../../../lib/shared/providers/ai_providers.dart)、[控制器](../../../lib/shared/services/ai/chat_session_controller.dart)、[Agent](../../../lib/shared/agent/agent.dart) | 排队、附件准备、离页托管、取消、历史变更保护、后台专家结果投递 | 仅有一个待发位置和一个移除回调。离页会把它放进固定的 `queued_chat` 槽。保留页面与运行态分离，改为按输入 ID 管理，所有入口共用每会话一个调度点 |
| [作品执行器](../../../lib/shared/services/ai/chat_turn_runner.dart)、[终态](../../../lib/shared/services/ai/chat_turn_outcome.dart) | 完成、取消、失败、文本、用量和工具写入归属 | `AgentNextTurnApplied` 能在同一 requestId 下更换 sourceTurnId。单看请求返回值会漏掉前一轮。按实际消费的输入确定轮次，保留现有工具回滚归属 |
| [微信转发器](../../../lib/shared/services/remote/run_output_forwarder.dart)、[订阅表](../../../lib/shared/database/daos/session_subscriptions_dao.dart) | 按会话订阅，观察运行态从忙变闲，再取最近的助理文本 | 订阅无法辨认本轮来源。复用微信创建的对话前，必须同时处理最终转发、主动通知、状态查询中的 recent_output 和重启重挂，防止本地结果从其他出口流出 |

## 其他接入点

下表以初稿的代码基线 `94e127d2` 为起点，列出实施时需要核对的入口。右栏描述设计目标，部分能力仍待实现。

| 已有代码 | 需要补齐的能力 |
| --- | --- |
| [会话 DAO](../../../lib/shared/database/daos/ai_chat_session_dao.dart)、[应用库](../../../lib/shared/database/app_database.dart) | 全局会话读写、渠道绑定和默认入口唯一性，作品查询与全局查询分离 |
| [AssistantCoordinator](../../../lib/shared/services/ai/assistant/coordinator.dart)、[用量统计](../../../lib/shared/services/ai/usage_service.dart) | 协调器仅做渠道适配，统计和详情按统一会话 ID 查询 |
| [Assistant 工具](../../../lib/shared/services/ai/assistant/tool_dispatcher.dart) | 直接查询和创建作品、跨作品只读检索、按需读取历史、显式跨对话发送和前台导航 |
| [微信桥接](../../../lib/shared/providers/remote_bridge_providers.dart)、[输出转发](../../../lib/shared/services/remote/run_output_forwarder.dart) | 拆出和渠道无关的委派能力，本地按对话和执行轮次交付结果 |
| [无界面运行](../../../lib/shared/services/ai/headless_session_turn.dart)、[会话持久化](../../../lib/shared/services/ai/session_persistence.dart) | 本地后台委派不激活作品对话，待答问题交给作者，沿用已有对话的中断恢复 |
| [会话命令](../../../lib/shared/services/ai/session_commands.dart)、[运行快照](../../../lib/shared/services/ai/session_queries.dart) | 复用同一条执行链，支持多条排队、插入、轮次归属、结果去重和等待策略 |
| [作品主区](../../../lib/desktop/widgets/workspace/novel_workspace_panel.dart)、[编辑页](../../../lib/desktop/pages/novel_editor.dart) | 逐个拆出可复用的内容区域，保留作品页现有的功能和生命周期 |
| [工作区导航](../../../lib/shared/providers/workspace_navigation_provider.dart) | 导航请求带上作品身份、目标宿主和定位信息 |
| [Android 外壳](../../../lib/mobile/app.dart)、[现有聊天入口](../../../lib/mobile/widgets/assistant_hub.dart) | 五个页面合并为作品、小幻、我的三页，增加本地全局入口。不依赖桌面端的微信桥接 |

## 数据归属与迁移建议

[应用库](../../../lib/shared/database/app_database.dart)管理所有会话元数据和全局消息，[作品库](../../../lib/shared/database/novel_content_database.dart)管理自身作品消息。下表列出目标结构及后续委派所需的记录。任务沿用作品会话身份。

| 记录 | 建议位置与标识 | 关键内容和约束 |
| --- | --- | --- |
| 全局对话和消息 | 应用库 AiChatSessions、AiChatMessages | 使用已有标题、模型、时间和软删除字段。本地默认对话直接按 `revi` 查找，专题各有独立 ID，微信单独维护地址绑定。按会话 ID 稳定回放历史和压缩结果 |
| 作品对话 | 扩展 AiChatSessions | 整理状态、最近活动时间。旧记录初始化为活跃，最近活动从已有记录初始化。运行态与整理状态分开。切换选中对话仍通过作品库的 novelStateDao |
| 原始请求和委派 | 应用库新增委派记录，主键 delegationId | 关联来源对话、原始作者消息 ID、发起工具调用、目标会话、inputId、要求快照、发送方式、等待组及状态。重放同一工具调用复用已受理记录。排队时尚未绑定执行轮次 |
| 执行轮次 | 应用库新增轮次记录，主键 turnId | 记录目标会话、首条输入 ID、入口、起止时间、终态、结果消息 ID 和必要摘要。重试同一作者消息也可有不同执行轮次。仅需为参与调度或渠道路由的轮次留记录，普通历史不回填 |
| 结果交付 | 应用库新增交付记录，主键为 turnId 与来源对话 ID 的组合 | 同一来源同轮多次补充只交付一次。记录待处理、已写入上下文、已撤销等状态及关联消息 ID。多个任务卡可以指向同一结果。按来源和状态查待处理结果 |
| 等待条件 | 按来源、原始请求、等待组 ID 关联委派 | 保存策略、成员和触发状态。成员使用委派 ID，避免排队时没有 turnId。按组一次性判定，结果先到也能在登记等待时重新计算 |
| 作品消息和引用 | 复用 AiChatMessages 及消息 metadata | 作品正文留在作品库。保存稳定输入身份、必要轮次关联和引用来源。任务卡仅存摘要与定位信息。消息压缩或回滚后仍能解释当次交付 |
| 小幻工作区和草稿 | 应用库按小幻对话 ID 隔离 | 视图快照沿用 AppStates 的单键串行写法。草稿、片段和资源引用独立于视图快照保存。未发送内容不进入模型历史，不把编辑正文复制到标签状态里 |

**迁移基线。** P0 核对的本地最新正式 tag `v0.12.0` 和调研时工作树的应用库均为 12，作品库均为 4。建议首先在应用库新增正式迁移，基线不变时为 13。复用消息 metadata 时无需升级作品库。实施时复查最新正式版和当前分支，检查历史建表、重建及列默认值。仅用项目允许的列、索引与主键，跨表有效性由 Dart 校验。验证全新库、受支持正式版直升、同秒消息排序、微信渠道配置与作品订阅保留、旧作品对话可读。

**旧 Assistant 退役。** 阶段 A 切换全部调用方后，停用 AssistantSessions、AssistantMessages、AssistantSessionDao 和 AssistantTurnRunner。旧 Assistant 对话、消息和未消费收件项不导入、不重放，不做双读双写。微信在切换后按地址建立新的全局会话，继续识别原有作品订阅。保留作品及其历史、微信配置、订阅和历史用量。升级时不执行旧表物理清理，后续若需删除，单独确认具体范围。

**收件与交付。** A 将微信通知绑定到新全局会话。建议将通知以带稳定事件 ID 的待处理记录写入应用库，消费时同库写入消息并确认该批事件。D 补充按委派轮次和来源去重、等待与唤醒，详见[交付顺序](execution.md#受理到交付的顺序)。旧 AssistantInbox 不再作为运行时依赖。

**迁移检查。** 逐项核对[旧表索引](../../../lib/shared/database/app_database_indexes.dart)、Drift 注册、历史升级步骤和用量查询。新库不再要求旧表存在。升级库即使保留旧表也不再读写其数据。应用库与作品库使用同一消息定义后，后续结构变更要分别核对两库的发布与迁移状态。

**日常删除。** 专题对话沿用统一会话的软删除语义。删除前提示在途任务，撤销该来源后续调度和关联，保留作品会话及正在执行的工作。作品对话被删除时，旧卡保留摘要并标明已删除，禁止按同名重新绑定。

A 落地统一会话与应用库消息存储，B 接入本地对话与草稿，C 接入工作区快照，D 增加整理、委派、轮次和交付记录，E 完成四端验收。各阶段按实际发布状态核对迁移版本。

## 开发前需要验证

- 同一章跨宿主切换时，文稿、保存状态和撤销记录能否共享，两个入口能否分别恢复阅读位置。
- 独立画布嵌入后的焦点、资源占用、悬浮对话归属和媒体生成去重。
- 现有会话队列如何支持多个来源连续排队，如何将输入与实际执行轮次对应起来，区分作品页续聊与委派结果。
- 本地查看微信创建的作品对话时，如何保持原有渠道权限和交付范围。

以上四项分别在 C04、C12、D04 至 D09、D15 验证。

## 作品分支

这一部分只做后续设计。本期不新增分支表、合并工具、入口或占位按钮。

现有的历史功能用来回到过去，作品分支要解决的是让两条创作路线从同一个版本出发、各自发展。例如作者建一个「女主反派版」，改掉人物动机和几章正文，主线保持不变。两边都能继续写，之后再比较差异，选择性地并入主线。

实现前要先验证三件事：现有历史能否重建跨资源一致的基准版本，媒体引用如何隔离，合并后如何维护实体关系。本期把资源解析和写入目标集中到统一入口，以后在这个入口加上分支身份即可。
