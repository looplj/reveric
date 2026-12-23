# 业务协议与执行语义

> 返回[方案总览](README.md)。任务状态只在总览的[实施任务](README.md#实施任务)维护。

业务方法以点分名称（如 `session.send`）注册，收发双方按同一份类型化字段约定编解码。控制、订阅与错误用 JSON，媒体与附件的原始字节用二进制块。见[线协议](wire-protocol.md)。

本协议对应 [T0 的来源无关业务契约](application-decoupling.md)，Host 只注册开放的方法，未注册的方法直接拒绝，不直接暴露 Provider、DAO 或全部本机命令。本机契约里有某个编辑方法，不代表它会被注册为远程方法。

## 地址、请求与能力

远程对象用 `deviceId + workId + resourceKind + resourceId` 定位，会话用 `deviceId + workId + sessionId` 定位。访问端不能提交本机磁盘路径访问文件；Host 把业务标识解析为本地路径，并核对对象归属和授权状态。

JSON 业务请求约定：

- 必带 `requestId`、已注册的方法名 `method` 和该方法定义的 `params` 对象。
- 每条会话写命令另带 `commandId`（UUID）。手动重试同一条未确认指令时使用新的 `requestId`，沿用原 `commandId`。

响应带相同的 `requestId` 和 `result` 或 `error`（`code`、`message`、`retryable`）。订阅事件带 `subscriptionId`、`generation`（订阅代次，每次重新订阅递增）、`sequence`（同一代次内递增序号）和内容版本。二进制资源按[资源块格式](wire-protocol.md#二进制资源块)关联请求、版本和偏移范围。

网络帧与 JSON 只存在于远程模块内部。业务快照可直接包含 Drift 数据类，由各模块的[编解码器](application-decoupling.md#远程在哪里转换)按字段白名单在 Host 编码、在 Client 解码回同一类型。Widget、Provider、Completer、文件句柄和审批回调都不进入协议。

| 方法组 | 阶段 | v1 方法与关键参数 | 结果与权限范围 |
| --- | --- | --- | --- |
| 握手后初始化 | M1 | `host.describe` | 返回设备信息、能力列表与协议限额，不返回密钥 |
| 设备级读取 | M1 | `model.list`、`agent.list` | 被访问端可用的模型目录、默认项和 Agent 列表，只读；不含 API Key、端点或代理配置 |
| 作品 | M1 | `work.list(cursor, limit)`、`work.get(workId)`、`work.create(kind, title?)` | 展示投影，不含软删除数据与 `contentDatabasePath`。`work.create` 仅创建空小说、剧本或画布，返回新作品 ID |
| 内容读取 | M1 / M2 | `resource.list/get/watch(workId, kind, id, cursor)` | M1 覆盖章节、人物、设定、大纲、节拍、场次、地图、关系、进展；M2 扩展普通画布、制片画布、素材库、剪辑、导演视图；没有通用的 `resource.write` |
| 会话读取 | M1 | `session.list/get/watch(workId, sessionId, cursor)` | 历史消息、运行阶段、共享待发送位置、待审批和提问的快照与增量 |
| 会话控制 | M1 | `session.create`、`session.send`、`session.cancel`、`session.queue.clear` | 全部走 `SessionCommands`。模型与 Agent 只能从 `model.list` / `agent.list` 中选，不填则用电脑默认值；发送时固定上下文 |
| 人工决策 | M1 | `approval.resolve(sessionId, approvalId, decision, scope)`、`question.answer(sessionId, runId, instanceId, callId, answers)` | 核对当前待处理请求、权限范围与有效期，一次性生效 |
| 插件展示 | M1 | 聊天消息内的只读 A2UI 工具卡（`plugin.card.get` 或随消息返回） | 仅返回可验证的 A2UI 模板与结果数据；不包含远程 TSX 插件页面运行时 |
| 资源与媒体 | M1 / M2 | `media.stat(resourceRef)`、`media.read(resourceRef, version, offset, length)`、`media.cancel(requestId)` | 无状态读取，不开句柄。M1 用于缩略图与原图；M2 复用同一组接口供音视频本机 Range 代理按块读取 |
| 输入附件 | M2 | `input.open`、`input.write`、`input.commit`、`input.cancel` | 聊天输入附件的流式分块暂存，提交后返回会话可引用的附件 ID；断线直接清理未提交暂存 |
| 订阅管理 | M1 | `subscription.close(subscriptionId)` | 离开对应区域时立即释放服务端订阅与客户端镜像 |

错误码至少包括：`unauthorized`、`peer_revoked`、`protocol_incompatible`、`capability_missing`、`host_offline`、`queue_full`、`context_changed`、`already_resolved`、`question_expired`、`resource_changed` 和 `limit_exceeded`。界面将错误码转成本地化说明，内部保留诊断信息。即使错误标为可重试，客户端也不自动重发写命令。

## 命令确认、去重与单槽队列

本机和远程入口共用 `SessionCommands`。Host 按会话串行处理提交并返回接收结果，运行态通过 `SessionQueries.watchRuntime` 订阅。共享待发送位置以被访问端 `AiChatRuntime` 为唯一真源。

处理一条会话写命令的步骤：

1. 使用已认证连接的设备身份和请求里的 `commandId`。
2. Host 按 `(peerDeviceId, commandId)` 查内存缓存。命中时复用同一个 `Future`，等待或直接返回原结果。
3. 未命中时调用对应的会话命令，把返回的 `Future` 先放进缓存，再等待结果并响应。发送指令沿用 `SessionCommands.submit` 的接收结果。`started` 只表示执行链已接收，不表示模型或工具已经成功。

### 断线与手动重试

- 请求发出后未收到回执就断线或超时，客户端将结果标为未确认，保留原文和命令 ID。重连时自动恢复订阅，刷新会话、队列、审批与提问，不自动重发任何写操作。
- 用户查看会话后主动重试原指令，沿用原目标、原输入和原 `commandId`。修改输入、切换目标，或在明确拒收后重新发送，均视为新命令并分配新 ID。
- Host 进程在内存中按 LRU 保留最近 256 条回执，断开连接不清空。未完成的调用共享同一个 `Future`，完成后再参与回执淘汰。
- Host 重启或回执被淘汰后，手动重试仍会触发一次新执行。去重只覆盖缓存保留期，不持久化回执，不引入命令租约或回执查询。

### 队列与输入框恢复

- 队列满时返回 `queue_full`，输入留在发送端输入框中。
- `session.cancel` 和 `session.queue.clear` 原子清空待发送位置，并在结果和事件中带回被移除输入的 `inputId`、`originDeviceId` 和原文。只有原输入设备恢复原文到输入框，其他端仅刷新状态。
- 发送端收到 `started` 或 `queued` 后清空输入框；明确拒收或结果未确认时保留原文。未发送草稿仅存于客户端内存，不持久化。
- 停止操作先返回 `cancelling`，执行链结束后发布终态；已经写入文件、数据库或发给供应商的操作不撤回。

## 不依赖页面的交互式执行

远程会话直接复用 T0 已经落地的 `LocalSessionCommands`、服务生命周期 `ChatHost` 适配与正常的 `ChatTurnRunner`。活动会话靠现有 keepAlive 存活，关闭电脑聊天页、切换作品或断开手机连接都不会销毁执行体。

远程发送和本机发送使用相同的模型、规则、技能和工具权限。手机不另建远程助手 Agent；IM 助手继续沿用原有独立会话模型。

## 审批与 AskUser

工具审批由被访问端的 `AiToolApprovalController` 持有。手机只提交 `approvalId`、决策和允许保存的规则范围；Host 从 broker 取出当前冻结的请求对象执行，不接受客户端伪造工具参数。两端同时处理时只生效一次，后到的一端收到 `already_resolved` 并刷新。

Agent 提问（AskUser）沿用现有 `PendingAskUser`（10 分钟提醒、30 分钟超时），手机断线不暂停计时。远程回答核对 `runId + instanceId + callId` 与截止时间；已超时则直接返回 `question_expired`，迟到回答不会作用于新请求。

审批期间断线不会触发自动批准；重连后重新加载当前快照，不重放断线前未送达的点击。

## 快照、事件与浏览上下文

- **内容订阅（替换快照）**：Host 转发本机 `*Queries` 的每一帧，首帧即初始快照，每帧带 `generation + sequence`。Client 丢弃旧代次、重复或倒序帧，整块替换内存状态。替换快照不需要水位和变化缓冲，见[应用架构解耦](application-decoupling.md#为什么内容查询不需要快照水位)。
- **会话订阅（快照水位 + 增量）**：会话消息追加、token 流和运行状态属于增量。订阅建立时，Host 先挂监听并缓冲变化，再读一致快照并标明水位，之后只发水位之后的事件；缺号、溢出或重连时重新拉取完整快照。
- **Token 合并**：Host 默认每 100 ms 或攒满 8 KiB 合并发送一次 token 增量，先到先发。运行状态、审批、提问和回合终态立即发送，发送前先刷出已缓存的文本增量以保持顺序。
- **隔离与上下文**：客户端快照按 `SourceRef / WorkRef / SessionRef` 隔离，不覆盖本地 `appDatabaseProvider`。用户发送消息时固定目标 Work、Season、Episode 等稳定 ID；目标已被删除时 Host 拒收，不悄悄改成电脑当前浏览的对象。只读视图只展示已保存数据，不同步电脑上未保存的表单草稿。
