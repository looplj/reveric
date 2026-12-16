# 验收场景与回归入口

[方案总览](README.md) · [A 统一 Chat Session](phase-a.md) · [B 对话与导航](phase-b.md) · [C 章节与画布](phase-c.md) · [D 任务委派](phase-d.md) · [E 全面覆盖与跨端验收](phase-e.md)

## 统一会话验收

以下是阶段 A 的通过条件。以两份作品库、一个无作品的资料库、两个微信地址和可记录请求的模型验证。使用测试副本核查数据库内容与升级结果。

| 场景 | 需要核对的结果 |
| --- | --- |
| 显式全局与无效作品 | 无作品、未连接微信时也能创建全局 Chat 并收到流式回复。作品入口传空串、纯空白或已删除的作品 ID 均失败，不创建全局会话 |
| 本地默认身份 | 同一空库并发打开两次，只有一条 `id = 'revi'` 的本地默认会话。再次打开保留选模和历史。用另一资料库重复验证，两个来源的 `revi` 读写互不影响 |
| 保留 ID 与同名专题 | 模拟 `revi` 被其他类型会话占用，确认拒绝覆盖。创建标题为「小幻」的专题，确认其 ID 独立。阶段 B 再验证只有默认对话固定置顶且禁止改名、删除 |
| 作用域和模式 | 本地与微信全局对话均为 `novelId = ''`、`mode = chat`。真实作品保持原 ID、模式和父子关系，不出现虚拟作品。全局会话不进入可委派列表 |
| 消息与附件 | 三处发送相同文本，分别检查应用库和两个作品库的消息、附件及压缩摘要。缺少作品库时不改写应用库。切换与重启后顺序、模型、内容和附件仍一致 |
| 执行与权限 | 两种环境都能流式显示、取消、重试、统计用量。全局查看章节后仍无直接改稿权限。作品工具、审批、专家及回滚继续可用 |
| 渠道与通知 | 本地与两个微信地址分别发送，其中一个地址用字符串 `revi`。核对三个会话 ID 互异、历史与通知不串。重连后微信复用各自 ID，重挂订阅不重放旧 Assistant 收件项 |
| 升级与退役 | 新库缺少旧表仍能运行。升级库保留旧表时不读取、不回填、不双写。核对作品历史、当前会话、微信连接配置、作品订阅和历史用量未丢失 |
| 列表与清理 | 本地、微信、作品列表分别核对可见范围。模拟清理扫描时全局会话不会当成无主作品，作品清理不触及全局附件 |
| 平台 | Windows、macOS、Linux、Android 分别验证本地全局与作品入口。桌面三端验证微信，Android 验证未装配微信服务时仍可启动 |

从[执行器](../../../test/shared/services/ai/chat_turn_runner_characterization_test.dart)、[会话持久化](../../../test/shared/services/ai/session_persistence_test.dart)、[会话附件](../../../test/shared/services/ai/files/session_files_test.dart)、[存储清理](../../../test/shared/services/storage_cleanup_service_test.dart)、[用量](../../../test/shared/services/ai/usage_service_test.dart)及[订阅](../../../test/shared/database/session_subscriptions_dao_test.dart)扩展。新增真实旧库升级和空库全局对话的集成用例。

### 固定名称与设置

| 阶段 | 场景 | 通过条件 |
| --- | --- | --- |
| A07 | 分别构造本地、微信、作品普通 Chat 的最终系统提示词 | 三者均明确自称「小幻（Revi）」。无 Identity 分节和旧默认名称指令。协作偏好仅注入一次 |
| A07 | 对照专家、作品角色与主助手 | 专家和角色未被统一改名，用户姓名和专题标题不会被当成助手名称 |
| A07 | 用不同的可识别文本分别填入旧 Identity 和 Soul，再测试只有旧 Identity 的设置 | 第一组只采用原 Soul，第二组使用 Soul 默认值。两组均不注入或迁移旧 Identity，旧键是否留存不影响验收 |
| B14 | 在桌面和 Android 打开设置，编辑、保存、重启、重置 | 只显示一个「协作偏好」文本框。已有 Soul 正常回读，重置不带回旧 Identity 内容 |
| B14 | 切换专题、模型和渠道后分别提问并请求反馈 | 核对固定自称和协作方式，分别记录提示词检查与实际问答结果，不能用模板断言代替模型实测 |

## 核心验收场景

| 场景 | 预期结果 |
| --- | --- |
| 冷启动与无模型 | 空库启动进入唯一的默认对话。未配置模型时提示配置并保留草稿，手动新建、导入和编辑正常 |
| 独立选模与历史 | 两条小幻对话使用不同模型，切换后各自恢复模型、草稿、引用和标签。按需检索历史能注明来源。委派沿用目标作品对话的配置 |
| 直接处理与跨对话发送 | 查询章节原文无需新建任务。创建画布不触发素材生成。显式向空闲和忙碌的小幻对话各发送一次，目标标明来源，回复留在目标对话 |
| 预览和引用 | 同名作品、同 ID 条目不串库。连续主动导航复用预览，手动打开、编辑或固定后保留。原文变化后片段引用仍显示旧选段，资源引用读取当前版本 |
| 编辑与返回 | 同一章在两个对话和作品页共享改动及撤销记录，光标、选区和滚动位置各自恢复。在作品页打开可定位，单独在工作区编辑不覆盖作品页的最近位置。输入法组合和保存失败时不丢稿 |
| 画布与悬浮 | 在小说、剧本和独立画布中按已启用的能力验证节点引用及生成。最大化后从悬浮对话发送只投递一次，接收方不变。旧生成结果只进候选，不替换已采用版本 |
| 任务与作品对话 | 手动创建的普通作品对话首次接受本地委派后进入列表。两个来源复用时只列一次，可按作品或来源筛选。改名和状态同步，不切走作品页当前对话 |
| 共享轮次与回流 | A 发起、B 插入、C 排队。即使事件重复，A、B 本轮各收一次，C 只收自己的轮次。连续多条排队要求均能处理。作品页自行续聊不自动回流 |
| 等待与唤醒 | 分别验证异步、全部、任意和仅通知。前台回复不被打断，待确认问题及时可见，不同入口回答只生效一次。只要求检查时不写入 |
| 停止与删除 | 停止回复不影响后台。A 全部停止后，B 仍需要的共享任务继续，A 不被迟到结果唤醒。直接停止共享任务影响本轮所有来源。分别删除专题对话和作品对话，核对剩余记录 |
| 整理与归档 | 已完成仍可活跃。作者手动操作、小幻判断目标达成及闲置 7 天均可触发结束，运行中或待确认的不自动结束。新消息重新激活已结束对话，归档和恢复在两个入口同步 |
| 微信与中断 | 本地能查看微信创建的作品对话，不自动接管或转发。微信不能读写本地小幻对话和任务。进程重启后的表现与现有作品对话一致 |
| 四端适配 | Windows、macOS、Linux 宽窄窗口验证标题栏避让与侧栏折叠。Android 默认进小幻页，底部弹层两档可拖动，横屏画布和系统返回逐级恢复 |

## 多来源验收样例

1. A 委派 Y 检查伏笔，得到轮次 T1。B 在 T1 中插入两条要求，等待 Agent 确认已消费。C 给 Y 排队一条新要求。
2. T1 成功后重复发送一次完成事件。A、B 各收到一份结果，B 的两张卡指向同一结果。C 此时没有结果。全局任务列表只有 Y。
3. C 开始 T2，随后作者在作品页发起 T3。T2 只回到 C，T3 不回流。即使 Y 有微信订阅，三个本地轮次都不能触发微信下行。
4. 另起一次测试，在 T1 完成前让 A 全部停止。B 仍收到结果，C 正常排队，A 不再唤醒。再用直接停止 Y 重跑，确认各参与方看到停止状态。

## 回归入口

以下是实施阶段的回归入口，不代表这些新行为已经通过测试。

- 会话与渠道沿用[统一会话验收](#统一会话验收)，结合[微信桥接](../../../test/shared/providers/remote_bridge_providers_test.dart)验证结果归属。
- 队列、状态、问题和审批：参考 [共享会话命令用例](../../../test/shared/services/ai/chat_session_controller_handoff_test.dart)。[无界面执行用例](../../../test/shared/services/ai/headless_session_turn_test.dart) 覆盖的是自动处理问题的旧行为，本地人工等待的路径需要单独验证。
- 编辑与变更：从 [桌面章节](../../../test/desktop/widgets/workspace/chapter_editor_test.dart)、[Android 章节](../../../test/mobile/pages/chapter_editor_page_test.dart)、[独立画布](../../../test/desktop/features/production/canvas_work_test.dart) 和 [变更回退](../../../test/shared/services/working_overlay_test.dart) 扩展。
- 跨入口场景：同一部作品分别从小幻页、完整作品页和任务卡进入，对比最终保存的内容、选中的会话和实际的消息接收方。桌面原生窗口、Android 输入法、横屏、后台和进程恢复需要在真机或等价环境上核对。

## P0 测试基线

P0 已用 `fvm flutter test --no-pub --reporter expanded` 一次运行以下 12 个文件，170 项通过。这些测试记录 P0 时的行为。旧 Assistant 用例只作为迁移前的行为参考，相关断言迁入统一 Chat 测试后再退役。新增行为需另行验证。

- 后台、队列和回滚见[后台执行](../../../test/shared/services/ai/headless_session_turn_test.dart)、[排队消息](../../../test/shared/models/queued_chat_message_test.dart)、[面板切换](../../../test/desktop/widgets/ai/chat/session_queued_message_store_test.dart)、[交接](../../../test/shared/services/ai/chat_session_controller_handoff_test.dart)、[回滚](../../../test/shared/services/ai/chat_session_controller_rollback_test.dart)、[作品执行器](../../../test/shared/services/ai/chat_turn_runner_characterization_test.dart)。
- 助理和渠道见[协调器](../../../test/shared/services/ai/assistant/coordinator_test.dart)、[工具分发](../../../test/shared/services/ai/assistant/tool_dispatcher_test.dart)、[微信装配](../../../test/shared/providers/remote_bridge_providers_test.dart)。
- 持久化见[作品会话 DAO](../../../test/shared/database/ai_chat_session_dao_test.dart)、[会话持久化](../../../test/shared/services/ai/session_persistence_test.dart)、[助理压缩](../../../test/shared/database/daos/assistant_session_dao_compaction_test.dart)。

## 验收记录

按任务编号记录平台、提交、前置数据、操作、预期、实际结果及证据。跳过时写明原因和未覆盖范围。任务进度统一更新到[总览](README.md#实施任务)。

| 任务 | 平台与版本 | 前置条件与操作 | 实际结果及证据 |
| --- | --- | --- | --- |
| P0 | 调研基线 f205b3be | 运行上列 12 个现有测试文件 | 170 项通过，仅覆盖原有行为 |
