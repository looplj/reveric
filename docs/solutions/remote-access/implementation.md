# 实施落点

> 返回[方案总览](README.md)。任务状态只在总览的[实施任务](README.md#实施任务)维护。

T0（应用架构解耦）第 1～4 批本机契约已合入 `unstable`。远程实现直接接在这些契约之上，不另建第二套业务接口或运行态；现有文件保持原路径，不顺手重组目录。

## 新增 `lib/shared/services/remote_access/`

### M1 模块

传输、Host、Client 按职责分文件；业务适配按业务分文件，一个业务的方法描述、编解码器、远程实现和 Host 注册放在同一个文件里，新增业务只加一个文件。

- `transport.dart`、`lan.dart`：`RemoteTransport`（收发文本帧和二进制帧）与局域网 WebSocket 实现（MVP 的 `DirectTransport`，未来可扩展至 `wss://` Tunnel）；包含控制优先的有序写入器、局域网监听、DNS-SD 发现（`_reveric._tcp`）和指数退避重连。
- `protocol.dart`：消息信封、`RemoteCodec<T>`、`RemoteMethod<Req, Res>`、`RemoteQuery<Req, Snapshot>`、协议版本、能力与错误码；不含 Provider 或数据库类型。
- `host.dart`：鉴权后按已注册的方法分发，管理 Host 侧订阅；只做协议到业务契约的转接，不放业务逻辑。
- `client.dart`：`RemoteClient.call` / `watch`，负责请求关联、超时、订阅建立与断线后重新订阅。
- `novel.dart`、`chapter.dart`、`session.dart` 等：各业务的描述、编解码器、`RemoteNovelQueries` 这类远程实现和 Host 注册。`session.dart` 另含Host 进程内按设备与 `commandId` 去重的缓存（最近 256 条回执），手动重试未确认指令沿用原 ID。
- `media.dart`：无状态资源读取 `stat` / `read(resourceRef, version, offset, length)`，M1 服务缩略图和原图。
- `identity.dart`、`pairing_orchestrator.dart`：本机 `deviceId`、5 分钟一次性邀请二维码、电脑确认、每设备随机 `deviceToken`（Host 存 SHA-256 哈希，Client 存主库表 `remote_access_hosts`）与撤销。

T01 在 `transport.dart`、`lan.dart`、`protocol.dart`、`host.dart` 和 `client.dart` 实现通信与订阅。设备接入使用 T02 的扫码配对和 Token 鉴权。T05 和 T06 分别接入会话与作品等业务。

### M2 扩展模块

- `media_proxy.dart`：手机本机 `127.0.0.1` 最小直通 HTTP Range 代理，将 `HEAD` / `GET Range` 转为 `media.read` 并支持 seek/关闭取消（实测需要再加区间缓存）。
- `input_upload.dart`：聊天输入附件的顺序分块流式暂存、提交与断线清理。

### 二期预留（MVP 不建文件）

- `relay.dart`、`secure_channel.dart`、`generated/` 等留到第二阶段实施。

## 主库表与 DAO（M1）

`lib/shared/database/app_database.dart` 新增 `remote_access_clients`、`remote_access_hosts` 两张表（仅含 MVP 列，详见[本地存储](settings-and-deployment.md#新增表mvp)）。DAO 按既有 `lib/shared/database/daos/` 约定新增，只由远程访问 Service/Orchestrator 调用。

## 新增 `lib/shared/providers/remote_access_providers.dart`（M1）

组合依赖、应用根生命周期、活动连接状态、设备切换与远程数据源装配。网络连接生命周期不绑定到单个聊天页，不覆盖全局本地 `appDatabaseProvider`。

## 复用现有会话与审批链路（M1）

- `lib/shared/services/ai/session_commands.dart`、`session_queries.dart`、`session_input.dart`、`chat_session_controller.dart`、`lib/shared/providers/ai_providers.dart`：由 `session.dart` 的 Host 注册直接复用，无需另建执行链。
- T05a 新增 `SessionHistoryQueries`（放在 `lib/shared/services/ai/`）及其本机实现，在 `lib/shared/providers/session_access.dart` 按 `SourceRef` 装配历史查询。作品内列表和会话消息分别传入 `WorkRef` 和 `SessionRef`，原有运行态和命令仍按 `WorkRef` 装配。
- `lib/shared/agent/tool_approval.dart`、`lib/shared/services/ai/pending_ask_user.dart`：直接复用现有冻结参数和超时语义。

## 移动视图与共享聊天

### M1

- `lib/mobile/pages/library_page.dart` 增加远程设备切换入口；
- T05a 将 `novel_chat_page.dart` 和 `lib/shared/widgets/ai/chat/` 接入会话契约，从作品页进入时沿用作品所属设备。
- AI Tab 的 `mobileChatSessionsProvider`（`lib/mobile/providers/chat_providers.dart`）按 `localSource` 取最近 5 条普通对话。`lib/mobile/pages/chat_page.dart` 保留 `novelsProvider(localSource)`，进入聊天也沿用本机来源。
- `novel_editor_page.dart`、`lib/mobile/features/screenplay/editor_page.dart` 及正文、人物、设定、大纲、场次、地图、关系图、进展等已有移动视图接入远程只读来源。仍从 `contentDatabasePath` 打开本机内容库的视图，先迁到对应的 `*Queries` 再接远程，未迁移的视图在 M1 显示不支持提示；
- `lib/shared/widgets/ai/chat/` 的选模、AskUser、审批与只读 A2UI 工具卡按来源分发；
- 点击尚未移植的复杂工作区（普通画布、制片画布、剪辑、导演台）显示明确只读不支持提示，不走本机库。

### M2

- 复用 `lib/desktop/features/canvas/widgets/canvas_board.dart`、`lib/desktop/features/production/`、`lib/desktop/features/editing/`、`lib/shared/widgets/screenplay/director_shell.dart` 的共享/数据驱动视图（可复用部分放 `lib/shared/widgets/`，不让移动直接依赖桌面 page），新增：
  - `lib/mobile/features/canvas/region.dart`
  - `lib/mobile/features/production/region.dart`
  - `lib/mobile/features/editing/region.dart`
  - 移动导演台只读宿主。

## 设置、启动和本地化（M1）

- `lib/main.dart`：数据库初始化后恢复本机远程访问配置与监听（仅用户开启时），退出时停止监听并释放资源；不影响 IM 连接恢复路径。
- `lib/desktop/widgets/settings/settings_im_section.dart` 与 `lib/mobile/pages/settings_page.dart`：远程访问与“IM 连接”独立分区；新增共享设置区 `lib/shared/widgets/settings/remote_access_settings_section.dart`（配对二维码、设备列表与撤销、活动连接与一键断开、局域网可发现开关和本机地址）。
- 桌面页头按窗口帧规则增加活动远程连接状态标识，点击可查看并一键断开。
- 本地化同步修改 `lib/shared/localization/locale_keys.dart`、`assets/translations/en/remote.json`、`assets/translations/zh-CN/remote.json`。

## 依赖与平台配置

- `pubspec.yaml`：M1 仅引入 `nsd`、`flutter_zxing`（不引入 `flutter_secure_storage`）；M2 复用 `third/video_player` 已声明的 `video_player_android`（`VideoPlayerController.networkUrl` 打开 `127.0.0.1` 代理地址）。
- 平台权限检查：
  - `macos/Runner/Release.entitlements` 补齐 `com.apple.security.network.server`，`macos/Runner/Info.plist` 补齐 `NSLocalNetworkUsageDescription` 与 `NSBonjourServices`；
  - `android/app/src/main/AndroidManifest.xml` 检查相机与局域网发现权限；M2 为 ExoPlayer 在 `network_security_config.xml` 中仅对 `127.0.0.1` 放行明文（Dart WebSocket 不受此限）；
  - Windows 核对 Release 打包与首次监听防火墙行为。
- 第二阶段的 `protocols/remote_access/`、`server/relay/`、`server/cf/workers/relay/` 均在二期启动后再建，MVP 不提交空目录或占位文件。
