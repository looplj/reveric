# 架构与技术选择

> 返回[方案总览](README.md)。任务状态只在总览的[实施任务](README.md#实施任务)维护。

## 组件关系

本篇描述远程访问在现有应用解耦契约（[T0](application-decoupling.md)）之上的接入结构。本机来源和远程来源通过同一套业务契约进入展示层；Host 直接调用被访问端本机的查询、命令和资源接口。

```text
Android 作品 / 会话 / 媒体视图
              |
  业务展示 Provider / 来源无关契约（T0）
              |
       RemoteAccessClient
              |
    设备配对与授权（MVP: Token / 二期: 密钥+Noise）
              |
    JSON 控制消息 / 二进制资源块
              |
        RemoteTransport
         /           \
 DirectTransport   RelayTransport（第二阶段）
   /        \         /            \
局域网 WS  Tunnel   CF DO      自建 Go Relay
  (MVP)   (可扩展)  (二期)        (二期)
         \           /
       RemoteAccessHost
              |
   查询与订阅 / 会话命令 / 资源读取
              |
   现有 Service、Orchestrator、会话 Runtime
              |
      本机数据库、文件、模型供应商
```

- **MVP（M1/M2）**：两端均使用 Dart。桌面通过 `dart:io` 的 `HttpServer` 接受 WebSocket 升级（`DirectTransport` 的局域网实现）。控制与订阅使用 JSON，图片、音视频和输入附件传二进制块。业务层只依赖查询、命令和资源契约。Host 鉴权后按已注册的方法分发，Client 负责请求关联、订阅恢复和取消。
- **M2 媒体代理**：音视频播放器通过手机本机 `127.0.0.1` HTTP Range 代理按需调用远端 `media.read`，图片直接使用资源读取接口。两者共用同一条跨设备连接，播放不能长期占住停止、审批等控制消息的发送机会。见[媒体访问](views-and-media.md#资源媒体与临时数据)。
- **第二阶段可扩展性**：
  - `DirectTransport` 支持局域网 `ws://`，未来可直接扩展至 Cloudflare Tunnel 等 `wss://` 直连入口，业务协议与播放器无需改动。
  - `RelayTransport` 支持官方 Cloudflare Durable Objects 和自建 Go Relay（共用外层中转协议），端到端加密插在 `RemoteTransport` 之上；两种 Relay 只转发密文与流控，不理解作品 API 或持有解密密钥。

## 核心接口

远程模块只新增下面几个通用抽象，其余都是现有业务契约的远程实现。

| 抽象 | 职责 |
| --- | --- |
| `RemoteTransport` | 只收发文本帧和二进制帧。加密以 `SecureTransport(inner)` 组合包裹，局域网、Tunnel、Relay 只换实现 |
| `RemoteCodec<T>` | 业务类型与 JSON 互转，按字段白名单编码，解码回现有的 `Novel`、`Chapter` 等类型，不另建 `RemoteNovel` 一类模型 |
| `RemoteMethod<Req, Res>` / `RemoteQuery<Req, Snapshot>` | 一次定义方法名和请求、结果的编解码器，Host 与 Client 共用 |
| `RemoteClient` | `call(method, req)` 与 `watch(query, req)`，内部处理请求关联、超时、订阅和断线重新订阅 |
| Host 分发器 | `register(method, handler)` / `registerQuery(query, handler)`；注册即开放，没有另外的允许列表 |

接入方式是给现有契约加远程实现，并在已有的唯一装配点按来源选择：

| 现有契约 | 本机实现 | 远程实现 | 装配点 |
| --- | --- | --- | --- |
| `NovelQueries` | `LocalNovelQueries` | `RemoteNovelQueries` | `novelQueriesProvider(source)` |
| `ChapterQueries` | `LocalChapterQueries` | `RemoteChapterQueries` | `chapter_providers.dart` |
| `SessionCommands` / `SessionQueries` | `LocalSessionCommands` / `LocalSessionQueries` | `RemoteSessionCommands` / `RemoteSessionQueries` | `session_access.dart` |
| `SessionHistoryQueries`（T05a 新增） | 本机持久化与会话状态 | `RemoteSessionHistoryQueries` | `session_access.dart` |

远程作品只开放新建空作品，用一个只含创建的小接口，不为实现整个 `NovelCommands` 而写一堆不支持的方法。界面继续 `ref.watch(novelsProvider(source))`，不判断是否远程。

连接跟设备走：`remoteClientProvider(source)` 保活到用户断开或切换设备，从书架进入聊天不重连；订阅跟页面走，最后一个观察者释放时取消；电脑上的 Agent 任务不受手机断线影响。

## 依赖与边界

| 项目 | 阶段 | 方案选择 | 集成要求 |
| --- | --- | --- | --- |
| 凭据存储 | M1 | 沿用现有 `AppDatabase`（与 AI 供应商 API Key 同级） | 不引入 `flutter_secure_storage`，避免跨平台 Keychain/Keystore 额外复杂度 |
| 局域网发现 | M1 | `nsd`（DNS-SD，服务类型 `_reveric._tcp`） | 广播只带设备 ID、协议版本与端口，不带作品名或凭据 |
| 扫码 | M1 | `flutter_zxing`；复用已有 `qr_flutter` 展示二维码 | 纯离线（不依赖 GMS），Android 使用时请求相机权限，拒绝后支持手工粘贴配对内容；集成时核对 Windows/macOS 原生构建无异常 |
| 线协议 | M1 | WebSocket 文本 JSON + 二进制资源块 | 仅用 Dart 标准编解码，MVP 不引入 Protobuf 或 Buf |
| 媒体播放 | M2 | 桌面沿用 `third/fvp`，Android 复用 `third/video_player`（`video_player_android`） | 经手机 `127.0.0.1` HTTP Range 代理播放，不引入转码或 Android FFmpeg |
| 加密（参考） | 二期 | `Noise_IK_25519_ChaChaPoly_SHA256`（`cryptography`） | 二期升级非对称设备身份与端到端加密通道 |
| 跨网传输（参考） | 二期 | Cloudflare Tunnel / CF Workers + SQLite DO / Go + Caddy | 二期启动时再按实际需求评审落地顺序与工具链版本 |

依赖版本以实施时的锁文件为准。原生插件组合、平台权限和性能须按[验收方案](verification.md)在真机验证。

## 展示策略

- 优先复用已有 Flutter 组件。复杂 UI 用业务投影加真实组件展示，不让 Agent 临时生成 HTML。
- **M1 范围**：接入已有移动视图（正文、人物、剧本、设定、大纲、场次、地图、关系图、进展）、聊天和只读 A2UI 工具卡；尚未移植的复杂工作区（普通画布、制片画布、剪辑时间线、导演台）显示明确提示，不降级成假页面。
- **M2 范围**：补齐上述四个复杂工作区的移动端只读宿主。
- **插件边界**：聊天内的只读 A2UI 工具卡只传可验证的展示模板和数据，手机不安装或执行远端插件代码；未知模板版本回退为通用工具结果展示。**远程 TSX 插件页面渲染不在 MVP 范围内**。

## 风险与处理

| 触发条件 | 影响 | 处理与验收 |
| --- | --- | --- |
| 把 headless 入口当作远程交互入口 | 提问被自动按超时处理 | 复用 `LocalSessionCommands` 正常交互式 runner；关闭聊天页仍生成可回答的 `PendingAskUser` |
| 两端同时发送或断线重试 | 队列覆盖、重复生成与付费副作用 | 单槽原子接收、`commandId` 内存去重、重连只恢复订阅，未确认指令由用户决定是否重试 |
| 只替换页面入口，保留本机数据库和路径 | 串设备内容或资源打不开 | 复用 T0 设备命名空间（`SourceRef`/`WorkRef`）、只读能力集合与资源引用 |
| 复用可编辑组件，只隐藏顶层按钮 | 子菜单、快捷键或弹窗仍可写入 | 前端能力约束生效，Host 只注册开放的方法，执行越权测试 |
| 移动端或被访问端休眠 | 连接失效、状态陈旧 | 回到前台立即探测重连并用完整快照校准；明确以被访问端进程在线为前提 |
| 组播禁用、AP 隔离或防火墙拦截 | 发现或直连失败 | 支持已知地址与手工填写地址；失败时明确提示可能原因并退避重试 |
| 明文局域网被监听或篡改 | 内容泄露、消息被干预 | 启用前提示仅适用于可信局域网，不开放公网监听；配对、Token 鉴权与撤销始终生效，Host 只注册开放的方法 |
| 音视频读取占满带宽（M2） | 停止、审批等控制操作延迟 | 限制并发读取块数与发送队列上限，控制消息优先于下一批待发媒体块 |
| 原生插件与三平台组合异常 | 某平台构建或运行失败 | 以 FVM SDK 和 Windows/macOS/Android 实际构建及真机验收为准 |

## 参考资料

- [Dart WebSocket](https://api.dart.dev/dart-io/WebSocket-class.html)：App 内客户端与局域网传输基础。
- [nsd](https://pub.dev/packages/nsd)、[flutter_zxing](https://pub.dev/packages/flutter_zxing)：M1 新增依赖的平台支持资料。
- [Noise 官方规范](https://noiseprotocol.org/noise.html)：第二阶段端到端加密参考。
