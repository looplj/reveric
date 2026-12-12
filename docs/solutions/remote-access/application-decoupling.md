# 应用架构解耦

本文设计整个应用的业务访问方式：保留 Riverpod，逐步拆开界面、业务执行和本机存储之间的直接依赖，让同一个业务界面可以接不同的数据来源。远程访问是第一个用上它的场景，但本机功能、无界面任务和测试同样受益。

远程访问把这项工程记为 T0，任务状态统一在[远程访问实施任务](README.md#实施任务)维护。T0 先定下[身份模型](#身份来源与能力)和[会话模型](#会话模型)，再按[迁移顺序](#分批方式)逐个模块改造。每个模块独立验收和提交，合入后本机功能照常可用。某个模块达到[完成标准](#t0-完成标准)后，依赖它的远程任务就可以开始。[P0 业务切片 PoC](#p0业务切片-poc) 在作品和会话迁移完成后，用最小的传输验证这套设计。连接、加密和 Relay 不依赖业务模型，可以与 T0 并行开发，当前阶段暂不实施。本文不逐个列举全仓入口，也不要求一次重写全部代码。

## 目标与范围

成功标准有三条：业务界面只依赖业务身份、数据和动作契约，换数据来源时不用重写界面和业务规则；业务执行不需要打开对应页面；每份已提交内容和运行状态只有一个权威持有者。

改造范围是远程 MVP 会展示或控制的全部业务模块，即[平台展示差距](views-and-media.md#平台展示差距)和[业务协议](protocol.md)涉及的作品、内容、画布、会话、制片、剪辑、导演、插件与资源，包括这些模块在桌面、移动端、Agent、后台任务和 IM 中的读写路径。范围内的模块逐个迁移，不要求一次改完；远程 MVP 对用户仍然整体开放，入口在整体验收前保持关闭，见[实施任务](README.md#实施任务)。

不在范围内的：

- 远程不展示的本机功能（如设置、封面工作室）保持现状。
- 主题、语言、窗口、输入法、导航等属于当前设备的能力，继续留在当前设备，不包装成远程能力。
- 模块内部没有替换需求的实现，不为了形式增加接口。

本工程不实现远程传输、离线作品副本、多主同步、自动合并编辑、通用 RPC 框架或新的状态管理框架，也不调整已有的业务权限、数据删除方式、工具描述和平台功能范围。现有本机编辑能力全部保留，远程的只读限制由能力集合表达。

核心前提是作品和任务仍有明确的归属设备，远程访问中即被访问端。将来如果要支持多设备离线同时编辑，需要另行设计同步与冲突规则，本方案不靠藏一份可写的数据库副本来预留这种能力。

## 目标结构

```text
桌面 / 移动 Page 与 shell          Agent / MCP / RemoteBridge / 后台任务
          |                                         |
业务 region：展示 Provider、局部编辑态、用户动作       |
          └────────────────────┬────────────────────┘
                               ▼
                   按业务模块定义的访问契约
             查询与订阅 | 命令 | 运行状态 | 资源
                               |
                         按来源装配实现
  ├─ 本机实现 ─→ 业务 Service / Orchestrator / Runtime
  |                         |
  |                      DAO / 文件 / 模型与工具
  ├─ 测试装配：本机实现 + 内存数据库 + 延迟/故障装饰器
  └─ 后续远程实现 ─→ Client / 编解码器 / 传输 / Host
                                      |
                               同一套本机业务边界
```

依赖方向指向业务契约。契约里不出现 Widget、Riverpod Ref、DAO、数据库实例、companion（Drift 生成的写入参数类）、数据库路径或网络生成类型；Drift 生成的数据类可以作为读模型出现，规则见[模型](#模型不为分层而分层)。其余技术对象由实现负责转换。业务规则只在被访问端执行，远程实现只负责转送和映射，不另抄一套规则。

Page/shell 继续只组合区域、管理页面生命周期。Region 可以用 Riverpod，但读的是不区分来源的业务 Provider。绘制、排版这类叶子组件接收数据和回调；不要求把所有 Widget 改成纯组件，也不把一大串参数从页面逐层传到底。

### 四类契约

按作品、内容、画布、会话、制片等业务模块定义小而明确的契约。下面四类是按职责分的，不要求每个模块都写出四个类。

| 契约 | 对外表达 | 不承担 |
| --- | --- | --- |
| 查询与订阅 | 查询条件、分页、业务快照、变化后的状态 | SQL、表结构、调用方手动刷新数据库缓存 |
| 命令 | 保存内容、提交布局、发送输入、停止、处理审批等有业务含义的操作及结果 | 按任意方法名分发、通用表 CRUD、页面回调 |
| 运行状态 | 任务身份、阶段、进度、等待决策、结果和失败 | 暴露 Agent 实例、Completer 或取消令牌 |
| 资源 | 业务资源身份、版本、读取或播放句柄及释放 | 把被访问端的文件路径交给调用方直接打开 |

命令由拥有该业务的模块定义，跨模块流程由 Orchestrator 编排。Service 仍由 Provider 注入依赖，Orchestrator 仍按项目约定按操作创建。不增加全局 `AppRepository`，也不把所有 Provider 方法搬进一个万能接口。

已有 Service 能直接实现契约的就直接实现；只有确实要做存储或传输映射时才加适配器。不给每个 Service 配一层纯转发的类，也不用 `ServiceImpl` 命名。

### 本机实现的依赖约束

展开总图中的「本机实现」分支，从消费方到底层存储是四层单向结构，读写两条通道平行向下、互不横穿（Riverpod Provider 负责装配各层实例与窄回调，本身不构成独立业务层）：

```text
消费方（UI Region / Agent / MCP / RemoteBridge / 跨模块 Orchestrator）
            │                                 │
            ▼                                 ▼
应用契约：*Queries（读）                    *Commands（写）       ← 同层并列，互不依赖
            │                                 │
            ▼                                 ▼
本机实现：Local*Queries                    Local*Commands
            │                                 │
            │                                 ▼
            │                      *WriteService / 领域 Service ◄─ 只读窄回调（由装配层绑定）
            │                                 │
            ▼                                 ▼
存储层：  DAO / AppDatabase / NovelContentDatabase / 文件
```

> 已有 Service 能直接满足契约时，可省去薄的 `Local*` 适配层，直接 `implements` 对应契约。

后续所有模块重构统一遵守五条约束：

1. **可实现契约，但内部不消费契约。** 沿用上文约定，已有 Service 可以直接 `implements` 对应契约，也可由薄适配器包装；但**本机写服务与底层领域服务内部不得去调用 `*Queries` / `*Commands`**，也不把 `SourceRef` 校验或只读门控下沉到底层服务。
2. **写契约不依赖读契约。** `Local*Commands` 不得注入 `*Queries` 做“先查整行对象、再传给写服务”。写服务按对象 ID 收参，在写服务内部（必要时于同一数据库事务内）直接读 DAO，避免同层横向耦合和事务外读快照（TOCTOU）。业务校验以事务内的读取为准；事务外可以先查一次以便尽早报错，但不作为正确性依据。事务外已产生、无法随事务回滚的副作用（如已导入的图片资产），在后续校验或写入失败时不要求回收：只要没有业务记录引用它、不改变业务结果，就作为游离数据留给统一的数据清理。
3. **写服务只做写，不对外暴露读接口。** 写服务内部直接调 DAO 做查重、状态校验或 read-modify-write 属于持久化实现细节；但不得为了方便其他服务向外暴露 `getXxx` / `findXxx` 充当 DAO 代理。
4. **跨模块协作不直接读其他模块的 DAO。** 跨模块消费与编排（如页面、Agent、跨模块 Orchestrator）通过稳定 ID、公开查询或资源引用协作；单个本机领域服务需要读取另一库的只读元数据时（如 `WorkingOverlayService` 读作品字段、`StoryboardService` 读 `contentKind`），不反向调用 `*Queries`，也不直接注入另一模块的写权限 DAO 或整个主库，而是通过窄只读函数参数声明需求（如 `Future<Novel?> Function(String novelId) readNovel`、`Future<String> Function() resolveContentKind`），由装配层绑定只读实现。注入的依赖（服务与只读回调）一律必填、非空，不用 `null` 表示“不需要”或“不可用”：漏绑在编译期暴露，而不是运行时静默返回空结果。派生实例的方法（如 `forNovel`）原样传递全部依赖；确实用不到某项依赖的调用方也要显式传入实现。
5. **更新按字段部分更新。** 更新类命令和写服务只收对象 ID 加要改的字段，字段参数统一用 `Optional<T>`（`lib/shared/models/optional.dart`），默认 `const Optional.absent()`：`absent` 表示未提供、不写这一列，`present(value)` 表示写入新值；可空列用 `Optional<T?>`，`present(null)` 表示置空；不可空列用非空的 `T`，编译期就无法传入 `null`。不再用 `null` 兼表“未提供”。依赖当前行的业务规则（如查重、字段联动）由写服务在事务内读当前行判断，调用方不先读整行补齐再整体覆盖，否则会把并发修改写回旧值。`Optional` 只出现在契约和写服务参数里，到 DAO 再转成 Drift 的 `Value`，契约不暴露 `Value` 或 companion。

### 模型不为分层而分层

要解耦的是数据的访问方式，不是数据类型。Drift 生成的数据类是不可变值对象，不持有数据库引用，构造函数公开，手机端不打开数据库也能创建。所以它们可以直接作为契约的读模型，比如画布快照直接包含 `CanvasNode`、`CanvasEdge`。

| 界面与契约中 | 规则 |
| --- | --- |
| DAO、数据库实例与 Provider、companion、数据库路径 | 禁止，只出现在本机实现和装配内部 |
| Drift 数据类、已有业务模型 | 允许，作为读模型和快照内容 |
| Protobuf message | 禁止，只出现在远程模块内部 |
| 专门的展示模型 | 只在行中含有不能离开被访问端的字段时才建，见下文 |

要不要另建模型看字段，不看层级：行里有非空的本机绝对路径、秘密，或其他在访问端无法合法赋值的字段时，才为该实体建展示模型，路径改成资源引用。可空的持久化字段（如 `deletedAt`）不算理由，活动查询不返回软删除数据就行。命令参数仍由业务模块定义为强类型记录，不直接接收 companion。

查询按用例返回需要的数据。关系图可以直接读聚合投影，不必让手机模拟多次本机表查询。只有必须同时一致的数据才放进同一个快照；用 `combineLatest` 拼起来的两路流不算同一事务读取。

### 远程在哪里转换

转换只发生在远程模块里，业务模块、Provider 和界面都不知道远程的存在：

```text
Host：本机 Queries → 快照（含 Drift 数据类）→ 模块编解码器 encode → Protobuf → 安全通道
Client：安全通道 → Protobuf → 模块编解码器 decode → 同一快照类型 → 远程 Queries 的 Stream
```

每个可远程的查询、命令或事件注册一个类型化描述，写明请求类型、结果或快照类型，以及它们的编解码器。Client 订阅表和 Host 分发器按描述统一处理，不用每个模块手写一套远程实现；线上仍是 `app/v1` 里的类型化 oneof（Protobuf 的多选一字段），不传任意方法名或动态参数。

```dart
// 设计摘录：一个模块注册一次，Client 与 Host 共用
final class QueryDescriptor<Req, Snapshot> {
  const QueryDescriptor({required this.kind, required this.request, required this.snapshot});
  final String kind;
  final Codec<Req, List<int>> request;
  final Codec<Snapshot, List<int>> snapshot;
}
```

编解码器同时负责字段白名单：Host encode 时只写入允许出网的字段，Client decode 时用协议里的值构造回原类型。每对编解码器都用往返夹具验证，Protobuf 生成的类型不出远程模块。注册了描述不等于进入远程白名单，Host 授权另外判断。

## 身份、来源与能力

业务对象用“来源 + 作品 + 对象”定位。来源是稳定的逻辑身份，不是连接、URL 或数据库路径，重连不会产生新的来源。T0 只用一个明确的本机来源身份，远端来源以后由设备配对层映射，现在不提前引入密钥或设备注册表。

身份分两级，分别对应全局应用库和每部作品的内容库：

```dart
typedef SourceRef = ({String sourceId});                 // 设备级：作品列表、可选模型、技能、Agent 配置
const SourceRef localSource = (sourceId: 'local');       // T0 期间唯一的来源
typedef WorkRef = ({SourceRef source, String workId});   // 作品级：作品内容库中的对象
typedef SessionRef = ({WorkRef work, String sessionId});  // 第 2 批会话迁移时加入
typedef ChapterRef = ({WorkRef work, String chapterId});  // 第 3 批章节模块迁移时加入
// 其他对象在所属模块迁移时按同一形状补充，例如 CanvasRef = ({WorkRef work, String canvasId})
```

这组类型集中定义在 `lib/shared/models/work_ref.dart`，后续模块的对象引用也加在这里，不散落到各模块的查询文件中。对象引用一律由 `WorkRef` 加该对象自己的 ID 组成，不用无类型的通用 ID。Ref 是可比较的值，不携带路径、数据库实例、连接或 URL。

设备级查询按 `SourceRef` 装配，作品级查询按 `WorkRef` 装配。本机装配把 `WorkRef` 解析成现有的作品内容库路径：页面内沿用已有的内容库 Provider，不打开页面的执行复用 `CrossWorkResolver`（`lib/shared/services/ai/tools_cross_work.dart`）的作品解析与租约，本地 MCP 服务的 `McpWorkAccess` 已按这种方式访问作品，不另写一套解析。现在以 `databasePath` 作为 family key（Riverpod provider family 的参数）的 Provider，迁移时改用完整业务身份作 key，路径只留在装配处。

迁移期间两种入口会同时存在，按以下规则处理：

- 新增的契约和 Provider 一律以 Ref 为参数；未迁移模块的 `databasePath` 入口保持原样。
- 迁移某个模块时，在同一步把它的 family key 改为 Ref 并删除旧入口，不让新旧两套入口长期并存。
- 新代码用到未迁移的模块时，直接调用其现有入口，不顺带迁移该模块。

Provider family、页面状态、草稿和资源缓存都按完整业务身份隔离。只用 `canvasId` 或 `sessionId` 作缓存键会在不同来源之间串数据；请求执行中也不能靠全局的“当前设备”重新解析目标。动作在提交时固定来源和上下文，切页之后返回的结果仍归原目标。

来源只在装配处选择。业务 Provider 里不写 `if (remote)`，Widget 不判断电脑路径存不存在。可选能力用类型化的能力集合表达，比如内容编辑、会话控制、资源读取；“暂时断线”和“永久没有这个能力”分开表达。

界面按能力关闭不支持的动作，执行时仍重新校验。远程只读来源不提供内容编辑命令，但提供发送指令、停止、审批等控制命令；Agent 在被访问端按原有权限完成业务写入。抽出了本机命令接口，不代表要把全部方法开放到网络上。

## 作品模块

作品模块第一个迁移。它的读取是设备级的单表查询，用户写操作也已集中在一个 Service 里，不涉及运行态和编辑屏障，改动面小；`WorkRef` 也从这里产生，后续模块都以它为起点。

### 现状

以已提交代码 `babb229a` 为基线，作品读写已有 `SourceRef`、`WorkRef`、`NovelQueries`、`NovelCommands` 和对应的 Provider。`LocalNovelCommands` 只依赖 `NovelWriteService`，写服务按 ID 删除、按 `Optional` 部分更新，已移除公开的 `getNovel`。`createCanvas` 和 RemoteBridge 的创建、编辑作品也已接入命令。

仍需核对直接读取作品表的消费方和书架集合，见 [1.4、1.5](#第-1-批作品)。从 `Novel.contentDatabasePath` 打开内容库的调用方随所属内容模块迁移，回收站继续读 `deletedNovelsProvider`。

### 契约

```dart
abstract interface class NovelQueries {
  /// 活动作品，含草稿；书架与草稿箱的筛选和排序仍由调用方完成。
  Stream<List<Novel>> watchWorks(SourceRef source);
  Stream<Novel?> watchWork(WorkRef work);
  Future<Novel?> getWork(WorkRef work);
  Future<Novel?> findWorkByTitle(SourceRef source, String title);
}

/// 只收用户或外部入口发起的作品级写命令。
abstract interface class NovelCommands {
  Future<String> createNovel(...);
  Future<String> createQuickStartNovel({required String untitledTitle});
  Future<String> createCanvas({required String defaultTitle});
  Future<void> clearNovelDraft(WorkRef work);
  Future<void> deleteNovel(WorkRef work);
  Future<void> updateNovelStatus({required WorkRef work, required String status});
  Future<void> updateNovel({
    required WorkRef work,
    Optional<String> title = const Optional.absent(),
    Optional<String> description = const Optional.absent(),
    Optional<String> authorName = const Optional.absent(),
    Optional<String> category = const Optional.absent(),
    Optional<List<String>> tags = const Optional.absent(),
    Optional<String> type = const Optional.absent(),
    Optional<String?> sourceNovelId = const Optional.absent(),
    Optional<NovelCoverInput?> cover = const Optional.absent(),
  });
}

/// 封面替换来源；`cover` 为 `present(null)` 时移除封面。
sealed class NovelCoverInput {}
final class NovelCoverFile extends NovelCoverInput { NovelCoverFile(this.sourcePath); final String sourcePath; }
final class NovelCoverAsset extends NovelCoverInput { NovelCoverAsset(this.assetId); final String assetId; }
```

`novelsProvider` 改为以 `SourceRef` 为 key 的 family，`novelProvider` 改为以 `WorkRef` 为 key 的 family，调用处在同一步全部改完，不留旧入口。本机查询直接包装 `NovelDao` 现有的查询；本机命令 `LocalNovelCommands` 只依赖 `NovelWriteService`（不依赖 `NovelQueries`），校验 `WorkRef.source` 为本机后将 `work.workId` 转发给 `NovelWriteService`。`novelCommandsProvider(source)` 对非本机来源直接报只读错误，远程来源没有作品写入实现。

`NovelWriteService` 的写方法统一按 `novelId` 收参并在内部读 DAO：`deleteNovel(String novelId)` 返回 `Future<bool>`（存在则关库软删返回 `true`，不存在返回 `false`；`LocalNovelCommands` 拿到 `false` 时抛 `StateError('workspace.work_unavailable')`，导入失败回滚直接调用即可幂等收尾）；`updateNovel({required String novelId, ...})` 按[约束 5](#本机实现的依赖约束) 部分更新，字段参数与 `NovelCommands.updateNovel` 相同，取代现在的 `removeCover`、`coverSourcePath`、`coverAssetId` 和 `updateSourceNovel` 标志。封面文件导入在事务外完成；之后在 `_database.transaction` 内读当前行，记录不存在时抛 `StateError('workspace.work_unavailable')`，书架作品的标题查重以这次读取为准。事务内校验失败时，已导入的封面资产不回收，按约束 2 留给统一清理。`NovelDao.updateDetails` 同步改为只写传入的列。`updateNovelMetadata` 本来就是部分更新，参数同步改为 `Optional`。

### 规则

- 作品查询、作品命令、部分更新、遗漏入口和书架集合分别提交，见[第 1 批](#第-1-批作品)。
- **写入接口防的是写错来源。** 远程 MVP 中人对作品只读，`NovelCommands` 不提供远程写入；它的作用是让复用到远程来源的页面在入口处被拒绝，而不是悄悄写进本机数据库。所以必须在 T08 复用页面之前完成。
- **明确 `NovelCommands` 与 `NovelWriteService` 的边界。** 所有用户或外部入口发起的作品级命令走 `NovelCommands`，包括上表方法（含 `createCanvas`）以及 `RemoteBridge` 的 `createNovel` / `editNovel`。内部自动记账（`updateNovelWordCount`、`markContentEdited`、`updateNovelMetadata`）和纯本机文件/库生命周期（`ensureNovelContentDatabasePath`、回收站 `restoreNovel`、本地文件导入 `createImportedScreenplay` / TXT 导入 / 画布包导入）留在 `NovelWriteService`。回收站属于设置，不在改造范围内，`deletedNovelsProvider` 保持原样。书架集合（`novel_collection_providers.dart`）之后在本模块内单独迁移。
- **写服务不对外暴露读接口，跨库只读走窄回调。** 页面、AI 工具和 `RemoteBridge` 读作品记录统一走 `NovelQueries`；`NovelWriteService` 不对外保留 `getNovel`：
  - `LocalNovelCommands` 和导入回滚（`novel_import.dart`、`canvas_package.dart`）改为传 `novelId`，不再先读整行 `Novel` 再删改；
  - `RemoteBridge.editNovel` 只把请求里出现的字段包成 `Optional.present` 传给 `NovelCommands.updateNovel`，没出现的保持 `absent`，不再先读整行补齐后整体覆盖；
  - `WorkingOverlayService` 单字段回滚改走 `NovelWriteService.updateNovelMetadata`，审阅 diff 与 `contentKind` 读取改为注入必填的只读回调 `required Future<Novel?> Function(String novelId) readNovel`（`novel_providers.dart` 与 `McpWorkAccess` 绑定 `database.novelDao.get`；`canvas_package.dart` 的 `_writeCanvas` 同样由调用方显式绑定；`forNovel` 把回调传给新实例）；
  - `ProductionCanvasPackageOrchestrator`（`canvas_package.dart`）是跨模块导入编排器，由调用方（`package_actions.dart`）传入 `NovelQueries` 读取新建作品的 `contentDatabasePath`，不借道 `NovelWriteService.getNovel`，也不直接跨模块调 `novelDao`。
- **本机路径不出被访问端。** `Novel` 继续作为读模型：`contentDatabasePath` 是可空列，访问端可以合法地赋 null，所以不另建作品展示模型。这个字段不进远程白名单，编解码器不写入，Client 解码后为 null。现在从这个字段取路径的调用方，到各自内容模块迁移时改为由装配解析 `WorkRef`，第 1 批不顺带修改。
- **文件位置。** 新增 `lib/shared/services/novel_queries.dart`、`novel_commands.dart`，各自包含契约和本机实现；Provider 留在 `novel_providers.dart` 原处。

## 会话模型

会话在作品模块之后迁移（第 2 批）。它只用到作品模块的 `WorkRef`，不依赖内容模块的改造；本机马上就能受益，远程会话控制（T05）也只依赖这两个模块。

### 现状

以下核对于 2026-12-11，代码基线 `5e4ee8a6`：

- `ChatSessionController.send()` 返回 `Future<void>`。队列已被占用时，它只记一条 `queue occupied, ignoring send while in-flight` 日志就返回，调用方分不清“已排队”和“被忽略”，输入可能被静默丢掉。
- 待发送输入同时存在于 `AiChatRuntime.queuedMessage` 和 `ChatComposerStore.queuedMessage`，接收判定两处都看；停止回复时由页面的 store 决定是否把原文恢复到输入框。
- `ChatSessionController` 通过 `ChatHost` 依赖页面回调（`clearComposer`、`restoreComposerText`、`isMounted` 等），没有页面就无法发送。
- `runHeadlessSessionTurn` 把 AskUser 直接按超时处理，不能作为交互式的无页面入口。
- 工具审批由 `AiToolApprovalController` 按 `(ownerSessionId, approvalId)` 持有；Agent 提问由 `PendingAskUser` 按 `runId`、`instanceId`、`callId` 定位。这两处的身份已经够用，不需要改数据结构。

### 契约

```dart
sealed class SubmitOutcome {}
final class SubmitStarted extends SubmitOutcome { final String turnId; }  // 执行链已接收，不代表模型或工具已成功
final class SubmitQueued extends SubmitOutcome { final String inputId; }
final class SubmitQueueFull extends SubmitOutcome {}                       // 单槽已占用，输入留在提交方
final class SubmitRejected extends SubmitOutcome { final String code; }    // 模型无效、上下文失效、附件准备失败等

/// 共享待发送位置里的一条输入。originId 标识提交方：
/// 本机阶段是聊天面板实例，远程阶段是访问端设备。
final class SessionQueuedInput {
  final String inputId;
  final String originId;
  final String text;
  final List<AiMessageBlock> blocks;
}

typedef SessionApprovalRef = ({SessionRef session, String approvalId});
typedef SessionQuestionRef = ({SessionRef session, int runId, String instanceId, String callId});

/// applied、alreadyResolved、expired、notFound 四种结果。
sealed class DecisionOutcome {}

abstract interface class SessionCommands {
  Future<SubmitOutcome> submit(SessionRef target, SessionInput input);
  /// 停止当前回合，同时清空并返回待发送输入。
  Future<SessionQueuedInput?> stop(SessionRef target);
  Future<SessionQueuedInput?> clearQueue(SessionRef target);
  Future<DecisionOutcome> approve(
    SessionApprovalRef approval, {
    required bool allow,
    ToolPermissionScope? scope,
  });
  Future<DecisionOutcome> answer(SessionQuestionRef question, List<AskUserAnswer> answers);
}

abstract interface class SessionQueries {
  Stream<SessionRuntimeSnapshot> watchRuntime(SessionRef target);
}
```

`SessionInput` 在提交时冻结文本、附件、引用、handoff 和模型选择；附件在平台文件授权仍有效时读成字节，之后不再通过路径打开。`SessionRuntimeSnapshot` 包含阶段（`idle`、`running`、`cancelling`）、`queued`，以及待处理的审批和提问。消息历史仍由现有会话 Provider 和持久化读取，不放进运行态快照。

### 规则

- **队列只有一个真源。** 待发送位置的唯一真源是 `AiChatRuntime` 的单槽队列，接收判定在会话内串行完成。`ChatComposerStore` 的队列字段先降为镜像，迁移完成后删除。
- **只有提交方恢复原文。** 停止或清空后，只有 `originId` 对应的提交方把原文恢复到自己的输入框，其他面板只刷新状态。
- **无页面也能执行。** 无页面执行使用服务生命周期的 `ChatHost` 适配，页面回调只作可选反馈，业务判断不能依赖 `isMounted`。AskUser 走正常的 `PendingAskUser`：没人打开聊天页时，问题照样挂起等待回答，原有的提醒和超时规则不变。
- **接口刻意保持小。** fork、rollback、retry、删除会话、保存权限规则等操作继续走现有路径。远程确实需要时，再按同样的命令语义收进来。
- **本机没有“结果未知”。** `SubmitOutcome` 不含“结果未知”，这种结果只在远程链路上出现，由业务协议的[命令回执](protocol.md#命令确认去重与单槽队列)处理。
- **文件位置。** 契约和本机实现 `LocalSessionCommands` 放在 `lib/shared/services/ai/session_commands.dart`，输入冻结放在 `lib/shared/services/ai/session_input.dart`。远程侧的命令回执与租约另放在 `lib/shared/services/remote_access/command_receipts.dart`，两者职责不同。

这一步最脆弱的假设是：`ChatSessionController` 可以用不含页面行为的 `ChatHost` 驱动。如果某个页面回调实际承担了业务语义，就先把这部分移进 runtime，再做无页面入口，不另写一条平行的执行链。

## 状态与生命周期

| 状态 | 权威持有者 | 页面关闭后 |
| --- | --- | --- |
| 已保存的作品内容 | 被访问端的数据库和文件 | 保留，查询快照按需释放 |
| 活动任务、共享队列、待审批与提问 | 被访问端 Runtime | 按任务生命周期运行，不随观察页面释放 |
| 查询与运行态的镜像 | Riverpod 展示 Provider | 没人用时释放订阅，但不取消任务 |
| 未提交编辑、选中项、缩放、输入法状态 | 本端 region、Hooks 或现有 form/edit session | 按原编辑规则保存、提示或释放，不冒充已提交的业务状态 |
| 连接、读取句柄与临时资源 | 对应的来源或资源实现 | 最后一个使用者释放；任务持有的资源单独保活 |

Riverpod 继续负责装配、共享查询缓存和展示状态，但缓存不能变成第二份业务权威状态。命令成功后由权威查询流带来新内容，页面不用自己同时改数据库、列表缓存和运行态三份数据。

迁移后有多个写入方的模块，优先用项目已有的“Stream 读 + Service 写”。仍用单一 Notifier 读写的模块，完整迁移前保持原来唯一的写入口，避免中途变成“新 Stream 读 + 另一个缓存 Notifier 写”两套模式。

短命令持有操作级的资源租约；长任务由 Runtime 持有任务级租约，到终态释放。只用 `ref.read(...).action()` 发起的任务也必须能正常完成，不能要求页面额外 watch 才能维持执行。订阅取消、用户取消任务、进程退出是三种不同的事件。

### 查询与命令的共同语义

- 查询要区分五种状态：未加载、最新数据、刷新中（保留旧数据）、不可用、失败。旧数据可以看，但不能当作最新状态继续提交编辑；收到外部变更时也不覆盖未保存的草稿。
- 每次观察先给初始状态，再给后续变化，两者之间不丢更新。跨表的一致性由本机的同一事务读取保证；顺序和重连校准交给后续的远程实现，界面只拿校准后的业务状态。
- 命令要区分拒收、已接收和完成。短保存“完成”指已持久化；长任务接收成功后返回任务身份，结果通过运行状态观察。排队失败必须有明确结果，不能用正常返回的 `Future<void>` 表示。
- 超时或断线可能意味着结果未知，不能一律当失败去重试。本机契约不含这种状态，它只出现在远程链路上，命令租约和去重由后续业务协议实现，见[会话模型](#会话模型)。
- 错误带稳定的业务码和诊断，UI 负责本地化展示，Agent 工具拿到实际诊断。调用失败时不退回空列表、默认对象或本机来源来假装成功。
- 订阅按对象或可见范围建立，大列表分页，变化合并和缓存都有上限。不做覆盖整部作品全部数据的常驻广播。

### 展示反馈与业务执行

动画完成、自动滚动、焦点和镜头移动是展示反馈，不代表业务已完成。现有的本机动画节拍可以保留为可选反馈，但等待要有上限，页面退出或没人观察时可以释放；远程观看者不参与被访问端的动画节奏控制。

编辑提交屏障则有业务意义：排版、导出、布局之前，要先处理未提交的编辑、拖拽和 CJK 组词。屏障可以由编辑区注册，但要通过专门的编辑协调器调用，底层存储服务不持有 Widget 或 controller。没有编辑页面时命令照样执行；有未完成的编辑时，沿用现有的阻止、提交或冲突处理，不靠忽略草稿来实现“无界面运行”。

## 具体示例：画布订阅与节点位置保存

下面以当前画布为例，演示一条读写链怎么迁移。画布在第 3 批才迁移，选它作示例是因为它同时涉及查询、命令、编辑屏障和 AI 活动，覆盖面最全。代码块是设计中的接口和调用摘录，不是已提交的实现，也不代表完整画布只需要这些字段或方法。

### 当前代码的耦合

实际参考文件：

- [canvas_board.dart](../../../lib/desktop/features/canvas/widgets/canvas_board.dart)：同时读取内容、元数据和本机 Service；部分拖拽路径直接保存坐标；注册 AI 动画节拍器。
- [canvas_region.dart](../../../lib/desktop/features/canvas/widgets/canvas_region.dart)：创建 `CanvasEditSession`，注册布局前的编辑屏障，并装配 Board。
- [canvas_providers.dart](../../../lib/shared/providers/canvas_providers.dart)：以 `databasePath` 装配 Service，内容查询返回 Drift 的 `CanvasNode` / `CanvasEdge`。
- [canvas_service.dart](../../../lib/shared/services/canvas_service.dart)：校验和写库、合并内容流，并持有按数据库实例关联的布局屏障。
- [canvas_flow_adapter.dart](../../../lib/desktop/features/canvas/widgets/canvas_flow_adapter.dart)：将 Drift 节点转换为 flow 节点，flow 数据中仍保留原始数据库节点。

当前 Board 的相关调用可以缩写为：

```dart
final contentAsync = ref.watch(
  canvasContentStreamProvider((
    canvasId: canvasId,
    databasePath: databasePath,
  )),
);
final service = ref.read(canvasServiceProvider(databasePath));

// 当前无 editSession 的拖拽结束分支；正常编辑会话另有提交路径。
service.updateNodePosition(
  nodeId: node.id,
  x: node.position.value.dx,
  y: node.position.value.dy,
);
```

所以只把内容 Provider 换成远程查询是不够的：写动作仍然落到本机 Service，节点类型和引用详情仍然依赖数据库，AI 动画还通过页面回调影响执行节奏。`editable: false` 也去不掉读取链上的本机依赖。

### 改造后的契约

画布模块拥有 `CanvasRef`、`CanvasSnapshot`、`CanvasQueries`、`CanvasCommands`。来源由作品引用携带；几何位置用普通数值表达，不把 Flutter `Offset` 或 flow controller 放进契约。

```dart
// WorkRef 见“身份、来源与能力”
typedef CanvasRef = ({WorkRef work, String canvasId});
typedef MoveCanvasNode = ({String nodeId, double x, double y});

abstract interface class CanvasQueries {
  Stream<CanvasSnapshot> watchCanvas(CanvasRef target);
}

abstract interface class CanvasCommands {
  Future<void> moveNode(CanvasRef target, MoveCanvasNode change);
}
```

`CanvasSnapshot` 是画布的不可变快照，包含画布条目，以及同一次事务读取得到的 `List<CanvasNode>`、`List<CanvasEdge>`。现有节点和边的列里没有本机路径或秘密，所以直接复用 Drift 数据类，不另建画布节点模型；活动快照不含软删除的行。以后如果某类节点引用图片等文件，该字段用资源引用表达。快照不暴露 companion 或数据库实例，远程模块也不另造一套画布模型。

`moveNode` 只是一个短命令的例子：成功表示坐标已提交，失败抛结构化错误。本机执行时要核对来源、作品、画布和节点的归属，不能只凭客户端传来的 nodeId 就调用底层更新。其他编辑命令按同样原则定义，但不会因此进入远程写白名单。

### Riverpod 和界面怎么接

来源装配为每部作品提供 `canvasQueriesProvider(workRef)`，以及按能力提供的命令入口。查询 Provider 只做业务契约的桥接：

```dart
@riverpod
Stream<CanvasSnapshot> canvasSnapshot(Ref ref, CanvasRef target) {
  return ref.watch(canvasQueriesProvider(target.work)).watchCanvas(target);
}
```

Region 用 `ref.watch(canvasSnapshotProvider(target))` 处理加载、错误和最新快照，再把数据交给 Board。Board 的目标输入形状是：

```dart
CanvasBoard(
  snapshot: snapshot,
  controller: controller,
  editable: canEdit && !editSession.editingLocked,
  onMoveNode: canEdit ? handleMoveNode : null,
)
```

这里只列了和本次改造有关的参数，详情、焦点等其他交互按现有分工保留。Board 不再接收 `databasePath`，也不再自己读本机 Service。flow adapter 接收业务节点；子节点、详情层、引用预览也要通过同一个业务引用取数据，否则耦合只是被藏进了子树。

`handleMoveNode` 把用户意图交给命令入口，同时保留现有编辑队列的顺序和错误处理：

```dart
Future<void> handleMoveNode(MoveCanvasNode change) {
  return editSession.write(
    'move:${change.nodeId}',
    () => commands.moveNode(target, change),
  );
}
```

`commands` 是装配到当前作品的命令能力，异步执行期间的资源存活由它自己保证；`editSession` 只负责协调当前界面的编辑。正常拖拽仍然先更新本地交互，再按现有的保存时机提交，这个例子不意味着要把拖动改成逐帧持久化。保存失败时保留草稿和错误供处理；权威快照回流时，保留仍然有效的选择、缩放和正在编辑的内容。

### 本机实现与状态回流

```text
读取：Region → 展示 Provider → CanvasQueries
     → 本机查询实现 → CanvasService / DAO → CanvasSnapshot

拖拽：Board → region / edit session → CanvasCommands
     → 被访问端的归属校验与业务写入 → DAO
     → 查询流的新快照 → Region → Board / flow controller

Agent：画布工具 → 同一业务命令边界 → 同一查询流
```

本机装配内部把 WorkRef 解析成数据库路径，再复用现有的 Service 和 DAO，路径不出装配处。可以让现有 Service 直接实现合适的契约，也可以加一层薄的本机适配来解析身份。不新增第二份画布状态仓库，查询回流时也不再触发保存。

当前的 `watchCanvasContent` 分别监听节点和边再拼起来，无法保证两者来自同一次事务。迁移时改为由 `tableUpdates(TableUpdateQuery.onAllTables([canvasNodes, canvasEdges]))`（Drift 的表变更通知）统一触发，在同一个事务里读节点和边，再产出一帧快照。测试要覆盖节点和边并发修改，不能只测单个节点移动。

布局前的编辑屏障从“底层 Service 登记页面回调”改到编辑协调器里，继续遵守 `CanvasEditSession` 的组词、写入等待和失败阻断规则。AI 活动通过带完整画布身份的观察接口传到显示层；保留本机有上限的节拍反馈，但动画播完不等于画布已保存。

后续的远程实现通过画布的类型化描述和编解码器，提供读取用的 `CanvasQueries` 和资源能力，返回同一种快照；它没有人工编辑能力，Board 的写入口关闭。Host 的查询复用本机查询实现，Agent 操作仍由被访问端的业务命令执行。普通构思画布的 Android 宿主和触摸适配属于后续远程任务。独立制作画布和剧集制作画布已有 Android 入口，随第 4 批一起迁移。

### 这条迁移怎么验收

1. 同一个 Region 分别接本机装配和测试装配（内存数据库加延迟/故障装饰器），不改 Board 就能显示内容、响应更新、展示失败；替换只发生在契约 Provider 的装配处。
2. 两个来源用相同的作品、画布和节点 ID 时，查询、动作、草稿、AI 活动和引用资源互不串用；切换来源后，迟到的结果不会落到新画布上。
3. 移动节点只提交一次，提交后查询回流；flow 同步不产生循环写入。写入失败时不显示已保存，也不清掉待处理的编辑。
4. 节点和边在同一次业务操作中变化时，不出现违反关联关系的中间快照；外部更新不覆盖未提交的编辑。
5. 没打开画布也能执行 Agent 操作；关闭页面会释放观察和动画等待，已接收的任务继续。编辑区打开时，组词期间仍然阻止布局和导出。
6. 只读能力下，按钮、拖拽、快捷键、详情层都提交不了命令；绕过 UI 直接调用，也会在执行时被拒绝。

现有回归基础包括 [CanvasService 测试](../../../test/shared/services/canvas_service_test.dart)、[Board 内容变化测试](../../../test/desktop/features/canvas/canvas_board_signature_test.dart)、[AI 活动测试](../../../test/shared/providers/canvas_ai_activity_notifier_test.dart) 和 [Agent 画布工具测试](../../../test/shared/services/ai/tools_canvas_test.dart)。迁移时补上述行为用例，断言的是行为，而不只是某个 Provider 或类被调用了。

## 远程如何实现 watch

`ref.watch` 始终发生在本设备内。网络上传的是订阅请求和数据消息，远程查询实现把消息转成本机的 Dart `Stream`，Riverpod 再把流里的状态交给界面。Provider、Ref 和 Dart Stream 对象本身不会上网。

以画布为例，两种实现向上提供同一个 `watchCanvas(target)`：

```text
本机：界面 ref.watch
        → canvasSnapshotProvider
        → 本机 CanvasQueries.watchCanvas
        → 本机数据库变化 → CanvasSnapshot

远程：界面 ref.watch
        → canvasSnapshotProvider
        → 远程 CanvasQueries.watchCanvas
        → Client 订阅表 / WebSocket
        → 电脑 Host
        → 电脑本机 CanvasQueries.watchCanvas
        → 电脑数据库变化
        → Host 编码推送 → Client 解码 → CanvasSnapshot
```

手机和电脑各自持有自己的订阅对象，由 WebSocket 关联起来。Host 不需要打开画布页面，直接用本机的业务查询契约建立观察。

### 一次订阅的生命周期

1. 手机进入画布，展示 Provider 第一次监听远程 `watchCanvas`。Client 先登记请求关联，再发出画布的类型化 watch 请求，参数里固定了设备、作品和画布身份。
2. Host 核对权限和对象归属，创建 `subscriptionId` 和订阅代次 `generation`，开始监听本机 `watchCanvas`。本机查询流的第一帧就是初始快照，之后每帧都是完整的最新快照。Host 给每帧分配递增的 `sequence`（同一订阅内的帧序号），编码后推送。不要另外先 get 再 listen，否则两步之间会漏掉更新。
3. 手机收到订阅确认和初始快照，Client 按订阅身份路由，解码成 `CanvasSnapshot` 发进本地流。确认和首帧按顺序交付；关联完成前到达的数据先缓冲，首帧不能丢。
4. 电脑上人工或 Agent 提交修改，本机查询产生新一帧。Host 编码推送，Client 用这一帧替换内存快照，再向流发出新状态，Provider 通知相关界面更新。
5. 同一作用域、同一查询的多个组件共享一个展示 Provider 的观察，不因每次 rebuild 重新发 watch。不同查询用不同的订阅 ID，复用同一条已认证连接，不为每个 Provider 新建 WebSocket。
6. 最后一个使用者离开时，Provider 释放流观察，Client 取消订阅并发送 `subscription.close`，Host 释放对应的本机监听。如果连接已经断了，Host 在连接失效时释放这条连接上的所有观察；关闭过程中迟到的数据按已关闭订阅丢弃。取消观察不会取消电脑上正在跑的任务。

### 为什么内容查询不需要快照水位

快照水位解决的是“先取状态、再听变化”中间那条缝：先查后听，会漏掉中间的写入；先听后查，同一次变化可能被应用两次。水位的做法是给初始快照标版本 N，之后只接受版本大于 N 的变化。只有推送相对某个基准的增量时，才需要它。

内容查询推送的是替换快照，每帧都是完整状态，不用和基准合并。Drift 的 watch 查询在注册表变化监听之后才执行，查询期间有写入会重新执行，所以本机流本身不丢更新。Host 只需转发每一帧并标上 `generation + sequence`，用来丢掉旧代次和重复帧。因此 T0 和内容订阅都不做水位和变化缓冲。

有两件事仍要守住：跨表一致性靠本机的同一事务读取保证，网络上的 sequence 修不好底层拼出来的半新半旧快照；会话的消息追加和 token 流属于增量，水位只保留在[会话协议](protocol.md#快照事件与浏览上下文)里。

### 推送哪些数据

网络推送和页面状态的粒度不同：页面拿到的始终是可用的业务状态，线上传的可以是替换快照，也可以是增量。

| 形式 | Host 推送什么 | Client 做什么 |
| --- | --- | --- |
| 替换快照 | 当前订阅范围的完整最新投影 | 替换该订阅的内存状态，再发出业务快照 |
| 类型化增量 | 相对明确基准版本的节点变更、消息追加等 | 校验基准版本，应用增量，再发出业务快照；对不上就重新获取快照 |

内容查询先用替换快照，再按实际数据量决定个别模块要不要加类型化增量；加增量的模块同时引入基准版本和水位。T0 不实现网络差分算法。历史消息和大列表按范围或分页查询，不每次把整部作品发一遍；媒体只传引用和元信息，视频字节不混进状态推送。高频状态可以合并，但审批、任务结果这类消息不能像动画事件那样随意丢弃。

### 断线与重连

Client 检查每个订阅的 `generation` 和 `sequence`：旧代次或已关闭订阅的数据丢弃，同代次的重复帧或倒序帧也丢弃。替换快照模式下缺号不用补发，下一帧就是完整状态。连接重建或 Host 重启后重新订阅，用新的首帧校准。

断线期间界面显示不可用或状态陈旧，内存里的上次快照可以继续看，但它不再实时更新，也不构成可离线使用的作品副本。Client 只为仍有观察者的查询重建订阅，用新的初始快照校准，不要求电脑保留断线期间的全部事件。授权被撤销时终止访问、释放数据，不再自动重试。

所以业务 Widget 不管重连、排序、拼接和恢复，这些都由远程查询实现负责。具体的消息身份和恢复规则以[业务协议](protocol.md#快照事件与浏览上下文)为准。

## 渐进迁移与完成门槛

### 分批方式

| 批次与明细 | 交付内容 | 批次验收条件 |
| --- | --- | --- |
| [1：作品](#第-1-批作品)（5 项） | 按来源和作品身份装配[作品查询与命令](#作品模块) | 可替换查询来源，非本机写入在入口被拒绝，本机操作保持原行为 |
| [2：会话](#第-2-批会话)（4 项） | 迁移[会话](#会话模型)发送回执、单槽队列、无页面命令与运行态订阅 | 桌面、移动聊天和 IM 保持原行为，不开聊天页也能提交、停止、审批和回答提问 |
| [3：内容与编辑](#第-3-批内容与编辑)（15 项） | 迁移章节目录、正文与编辑、人物、设定、剧本、地图、关系图、构思画布和审阅历史 | 每个模块的桌面、移动和 Agent 入口使用同一套校验，提交后从同一来源读取结果 |
| [4：复杂工作区与资源](#第-4-批复杂工作区与资源)（21 项） | 迁移制片、媒体任务、剪辑、导演、插件和导入导出 | 本机入口保持可用，调用方通过所属模块访问任务和资源 |
| [5：全局验收](#第-5-批全局验收)（6 项） | 对[改造范围](#目标与范围)内全部模块复查依赖、状态、资源和四平台回归 | 全部模块满足适用的 [T0 完成标准](#t0-完成标准)，方可进入远程整体验收（T11） |

### 模块与提交

**做完一个模块，验收通过就单独提交，再开始下一个。** 以业务模块划分提交，查询和命令分开定义、一起交付。作品已提交的历史分步保留，会话的 2.1～2.4 是同一模块的四个验收项。批次用于安排顺序，表中的依赖只列出需要先接通的业务入口。编号不表示完成情况，已合入的内容不拆历史、不重复提交。

- 同一模块的契约、本机实现、装配、已有桌面和移动入口、Agent 等调用方、必要的生成文件和回归测试放在同一个 commit。提交前核对暂存差异，提交后记录模块编号、commit、已跑的验证和未覆盖项。
- 同一个文件涉及多个模块时，只提交当前模块的改动。若一个模块仍无法独立验证，先按用户能完成的操作细分，再逐项实施。不要把同一操作的接口、实现、平台接入和测试分开提交。
- 每项按适用范围验证本机行为、查询来源替换、同 ID 跨来源隔离和写入限制。下表列出各模块特有的验收场景。已有两端入口一起切换，平台独有能力保持原范围。
- 读写一起迁移时，同时切换写入和刷新路径。只迁移读取时，原写入仍落到同一存储，查询流负责回流。若原 Notifier 同时拥有可写缓存，就把这部分读写放在同一个模块内。
- 沿用现有文件位置，优先原位抽取。移动、重命名及 schema 变更仍按项目规则单独处理。P0、传输、配对和 Relay 不计入下面的模块。

### 第 1 批：作品

| 编号 | 模块与范围 | 独立验收 |
| --- | --- | --- |
| 1.1 | 作品查询，覆盖列表、单部作品和按标题查找 | 换装配后书架与草稿箱各自显示正确的作品，软删除后列表和详情同步变化 |
| 1.2 | 作品命令，覆盖新建、快速开书、发布草稿、状态和删除 | 来自其他来源的写入被拒绝，本机同名校验和草稿规则不变 |
| 1.3 | 作品部分更新，含封面、来源作品、创建画布和 RemoteBridge 写入 | 只改作者时不覆盖并发修改的标题，明确清空与未提供字段可区分 |
| 1.4 | 作品查询遗漏入口，承接 1.1，核对移动端章节与关系证据跳转、素材选择器、助手和后台任务 | 只替换 `NovelQueries` 就能切换作品来源，助手不列草稿，目标作品不存在时不误开其他作品 |
| 1.5 | 书架集合，承接 1.1、1.2，覆盖集合定义、作品归属、计数和筛选 | 移入或移出后成员与计数一致，切换作品类型不串列表，导航偏好仍留本机 |

### 第 2 批：会话

发送、排队、命令和运行态订阅一起验收、一次提交。沿用[会话模型](#会话模型)的命令范围，消息历史仍由现有持久化链路读取。

| 编号 | 模块与范围 | 独立验收 |
| --- | --- | --- |
| 2.1 | 发送回执，加入 `SessionRef`，让 `send()` 返回 `SubmitOutcome` | 已启动和已排队可追踪到对应输入。桌面和移动端遇到 `SubmitQueueFull` 或 `SubmitRejected` 时保留文本、附件、引用及暂存模型 |
| 2.2 | 单槽队列，`AiChatRuntime` 持有带 `inputId`、`originId` 的输入，移除 `ChatComposerStore` 的队列副本 | 两个面板并发发送只排入一条。停止或清空只向原提交方恢复，附件准备期间取消不会重新入队，离页接力不重发 |
| 2.3 | 无页面命令，`LocalSessionCommands` 通过服务生命周期的 `ChatHost` 驱动现有执行链 | 不打开聊天页即可提交、停止、清队列、审批和回答 AskUser。同一决定只生效一次，IM 原有行为不变 |
| 2.4 | 运行态订阅，聊天面板改读 `SessionQueries.watchRuntime` | 重开面板能看到当前阶段、排队输入、待审批和待回答问题。关闭最后一个观察者只释放订阅，任务继续 |

### 第 3 批：内容与编辑

每个业务模块同时交付查询、命令、现有桌面和移动入口、Agent 调用与回归测试。章节的目录、正文、定位和编辑共用一次提交。其他模块引用章节或场次时，尚未迁移的部分继续使用原有入口，不要求先改章节或剧本。

| 编号 | 模块与范围 | 独立验收 |
| --- | --- | --- |
| 3.1 | 章节。目录和卷章树按 `WorkRef`，单章按 `ChapterRef`，`ChapterQueries` 覆盖列表、层级、最近写作与编辑、前一章、正文、预览和连续阅读。一起切换 `ChapterCommands`，覆盖建卷建章、重命名、移动、排序、软删除、正文保存、批量排版和 Agent 改写 | 目录不加载整部正文，按 ID 定位，迟到的查询不覆盖新章或草稿。跨卷移动后父级与章号一致，保存后字数和正文自动更新，排版遇到组词或保存失败时保留编辑态 |
| 3.2 | 章节批注与高亮，基于 3.1 迁移锚点、批注内容和颜色 | 正文变化后按现有规则定位，失效锚点不会标到另一章 |
| 3.3 | 人物档案，含标签、初登场章节、头像与照片引用 | 初登场章节须属于当前作品，改标签不覆盖照片，人物变更同步到选择器 |
| 3.4 | 技能、物品、势力和生物条目，共用条目读写及照片引用 | 同名不同类型的条目按 ID 读写，改状态不覆盖正文或照片 |
| 3.5 | 世界观与素材文档，含目录树、正文、移动和排序 | 不同目录下同名文档可区分，移动后名称路径与 ID 指向同一文档 |
| 3.6 | 小说大纲，含大纲文档、节拍及顺序 | 调整节拍后列表和详情一致，单字段改写保留其余节拍 |
| 3.7 | 伏笔，沿用现有章节和场次校验，迁移埋设、回收位置与状态 | 双端可定位到原章节，失效位置有明确结果，跨作品引用被拒绝 |
| 3.8 | 故事进度与作品概览，汇集状态快照及已迁移模块的摘要 | 外部更新可见，无快照、加载中和查询失败能区分 |
| 3.9 | 剧本结构，覆盖根设置、季、集、排序与概览 | 单季与多季切换后集归属和顺序正确，不能跨作品修改 |
| 3.10 | 分集大纲，基于 3.9 迁移集大纲和节拍 | 切集后延迟保存仍归原集，列表摘要与大纲内容一致 |
| 3.11 | 场次与剧本正文，基于 3.9 迁移场次属性、元素、文档编辑和出场统计 | 场次调整后正文、场次列表和人物出场信息一致，冲突时保留草稿 |
| 3.12 | 地图与地点，含子地图、地点层级、底图引用及已有生成操作 | 父子地图切换不串选中项，生成结束后结果归发起的地图 |
| 3.13 | 实体关系与关系图，复用对应实体、3.1 和 3.11 的证据定位 | 关系两端与图谱一致，证据能跳到原章节或场次，失效证据不误跳 |
| 3.14 | 构思画布，覆盖画布条目、节点、边、布局、引用与 Agent 活动 | 按[画布示例](#这条迁移怎么验收)验证一致快照、拖拽单次提交、编辑屏障和离页执行 |
| 3.15 | 改动审阅与历史，覆盖待审字段、接受、拒绝、提交记录和已有恢复操作 | 对同一资源交错执行人工保存和 Agent 修改，审阅结果可追溯，回退不覆盖无关改动 |

各模块迁移时就接入现有审阅和资源访问流程。3.15 负责跨资源的审阅与历史入口。第 4 批涉及文件的模块复用已有资源引用，缺少的资源能力随第一个使用它的模块补齐。

### 第 4 批：复杂工作区与资源

构思画布与制作画布分开验收。制作画布的独立作品入口和剧集入口复用同一套制片能力，涉及两者的操作都要验证。任务验收覆盖提交、进度、已有的取消或恢复操作、终态和资源释放。

| 编号 | 模块与范围 | 独立验收 |
| --- | --- | --- |
| 4.1 | 素材库与资源读取，含作品素材、共享素材、缩略图、版本与播放句柄 | 同一素材更新后预览换版，关闭播放器释放句柄，跨作品分享仍需确认 |
| 4.2 | 分镜与片段，基于 3.9、3.11 处理剧集、场次、镜头顺序与制作设置 | 分镜和列表对同一片段的修改互相可见，场次归属校验一致 |
| 4.3 | 制作画布，复用 4.1、4.2，覆盖节点、分组、连线、布局及历史 | 同一片段在画布与列表中一致，独立画布可在无剧集时使用，撤销不跨画布 |
| 4.4 | 生成输入，接入 4.1、4.3 的主体引用、风格、参考素材和已有认证流程 | 提交后修改面板不改变已接收任务的输入，失效引用明确报错 |
| 4.5 | 图像生成与候选结果，基于 4.4 处理生成、历史和选用 | 关闭面板后任务继续，重开能看到候选，选用只更新目标节点 |
| 4.6 | 视频生成，基于 4.4 处理任务状态、暂停恢复、重新生成和结果入库 | 区分停止等待与取消任务，旧任务迟到的结果不覆盖新选择 |
| 4.7 | 音频生成与音色，含试听、生成历史和片段选用 | 结束试听不取消生成，选用的结果能由素材库和画布按同一引用读取 |
| 4.8 | 视频处理，基于 4.1 处理截帧、裁剪、静音和音轨分离 | 处理失败时原视频不变，成功后能按原时间点和范围核对输出 |
| 4.9 | 网格图像，复用 4.1、4.3 处理拆分、拼接和放大 | 格子顺序与输出位置一致，部分放大失败能区分已完成和失败的格子 |
| 4.10 | 全景取景与视角派生，复用 4.1、4.3 保存取景参数与产物 | 切换节点后结果仍回到原节点对应的画布，重开可核对取景参数 |
| 4.11 | 媒体转写，基于 4.1 处理任务、恢复与转写结果交付 | 离页后仍能查到任务，恢复后同一结果只交付一次，临时音频按现有规则释放 |
| 4.12 | 剪辑时间线，覆盖工程、轨道、片段、素材引用和 Agent 编辑 | 多个入口打开同一工程时读到相同的已保存版本，切换工程不串编辑状态 |
| 4.13 | 剪辑预览与渲染，复用 4.1、4.12 处理播放和成片回填 | 预览退出释放播放资源，渲染按任务生命周期结束，结果只回填一次 |
| 4.14 | 3D 导演场景，含角色、道具、姿态、相机、运动轨迹和历史 | 场景重开能恢复已保存内容，批量命令与交互编辑遵守相同校验 |
| 4.15 | 导演预览与输出，复用 4.1、4.14 处理烘焙、帧图、视频和画布回填 | 导出前处理未提交编辑，关闭预览不误取消输出，失败能释放渲染资源 |
| 4.16 | 插件宿主查询，覆盖可用插件、作品绑定、已有页面数据与资源引用 | 切作品不复用旧页面数据，展示模型不含密钥或宿主路径 |
| 4.17 | 插件命令与任务，复用 4.16 的身份和权限，覆盖 UI 与 Agent 调用 | 关闭插件页面释放观察，任务状态仍可追踪，未授权操作在宿主被拒绝 |
| 4.18 | TXT 与资料文档导入，复用 3.1、3.5 的卷章和文档规则 | 用户取消、读取失败和导入成功可区分，卷章顺序与目录层级正确，导入失败沿用现有回滚 |
| 4.19 | 剧本导入，复用 3.9～3.11 的季、集和场次规则 | 导入后场次和元素属于正确剧集，失败不影响原作品 |
| 4.20 | 作品导出，按选择范围读取小说、资料和剧本，保留桌面目录与移动端分享流程 | 导出前处理未提交编辑，输出内容和顺序与所选范围一致，临时文件按现有规则释放 |
| 4.21 | 制作画布包，复用 4.1、4.3 处理打包、导入及关联素材和会话 | 重新导入后引用指向新作品，失败不影响原作品，缺失资源有明确结果 |

### 第 5 批：全局验收

逐项复查前四批的证据。发现缺口时按责任模块单独修复、补回归并提交，纯检查记录结论即可。

| 编号 | 检查范围 | 通过条件 |
| --- | --- | --- |
| 5.1 | 访问边界 | 逐模块检查桌面、移动、共享组件、Agent、MCP、IM 和后台任务，排除生成代码并逐条说明合法的本机装配依赖 |
| 5.2 | 来源与能力 | 两个来源复用相同对象 ID，切换时注入迟到结果。缓存、草稿、资源和命令均不串用，绕开 UI 也不能越权 |
| 5.3 | 并发与一致性 | 交错执行人工保存、Agent 写入和订阅刷新，检查部分更新、跨表快照、草稿保护与失败恢复 |
| 5.4 | 生命周期与资源 | 覆盖无页面执行、只用 `ref.read` 发起操作、最后一个观察者离开、切作品、取消和进程退出，核对任务与资源释放时机 |
| 5.5 | 可远程数据 | 逐项核对适用的类型描述、编解码往返夹具和字段白名单，确认数据库路径、文件路径和秘密不出端 |
| 5.6 | 平台回归 | 按模块列出 Windows、macOS、Linux、Android 已有入口，分别记录自动化结果、实机结果、未覆盖项和不适用项 |

### T0 完成标准

| 维度 | 通过条件 |
| --- | --- |
| 依赖 | 范围内的业务 region、展示 Provider 和展示组件不直接读 DAO、数据库 Provider、companion、被访问端的本机路径或远程 DTO；本机侧满足[本机实现的依赖约束](#本机实现的依赖约束)（`Local*Commands` 不依赖 `*Queries`、写服务不暴露读接口、领域服务不反向调用契约且不跨模块直读 DAO、注入依赖均为必填）。Drift 数据类作为读模型不算残留 |
| 可替换 | 每个模块都用本机装配和测试装配验证过同一份契约。换来源不改业务 UI，也不需要一长串底层 Provider override |
| 可远程 | 每个要远程的查询、命令和事件都有类型化描述和编解码器，往返夹具通过。含本机路径或秘密的字段已改为资源引用或排除 |
| 写入 | UI、Agent、后台任务用同一套业务校验和提交语义；写服务按 ID 收参并在内部（必要时同一事务内）读取校验，更新命令用 `Optional` 按字段部分更新，不依赖外部预读的整行快照，也没有平行的缓存写入口或因抽接口而扩大的权限 |
| 生命周期 | 无页面、只用 read 发起命令、关闭观察、切换作品、进程退出，这几种情况都有明确的结果和资源释放规则 |
| 状态 | 来源隔离、外部更新、未保存草稿、失败、不可用和结果未知都有可验证的行为，不用假的默认值覆盖真实状态 |
| 资源 | 资源引用、版本、读取和释放都走资源契约；展示组件不拿远端路径调用 File；本机导入导出仍按平台文件访问规则 |
| 平台 | Windows、macOS、Linux、Android 现有能力完成相关测试和实机回归。没覆盖到的项明确记录，只在宿主平台跑过不算通过 |

静态残留检查看调用链：`ref.watch` 本身不算违规，本机适配器导入数据库也是合法的。检查覆盖 `lib/desktop`、`lib/mobile` 和 `lib/shared` 的业务入口，排除生成代码后人工核对命中的位置。

完成标准按模块逐个核对。一个模块满足上表中适用于它的维度，就算迁移完成，依赖它的远程任务可以开始，例如第 1、2 批通过后即可开始 T05；资源、平台等维度只在该模块涉及时核对。T0 整体完成要求改造范围内的全部模块通过，这是远程整体验收（T11）的前提。

实施时用 `fvm flutter analyze --no-pub` 检查受影响的目录，按模块串行跑最窄的测试；Widget 测试加外部超时，生成源有变化时执行 `make codegen` 并检查生成差异。作品模块补 `NovelQueries` 在本机装配和测试装配下的用例。会话迁移可以从下面这些现有回归入口开始，再加入新契约的用例；画布的回归入口见[画布示例的验收](#这条迁移怎么验收)：

```bash
timeout 180s fvm flutter test --no-pub test/shared/services/ai/headless_session_turn_test.dart test/shared/services/ai/pending_ask_user_test.dart test/shared/services/ai/chat_session_controller_handoff_test.dart test/shared/services/ai/chat_session_controller_workspace_context_test.dart test/shared/services/ai/chat_session_controller_rollback_test.dart --concurrency=1
```

T0 不需要 Relay、S3 账号、真实模型调用或部署凭据。测试装配用内存数据库跑真实的本机实现，再用装饰器模拟延迟、重复状态和失败，不为每个模块手写内存版的契约实现。真实的远程传输和网络故障由后续任务验证，测试里替换来源证明不了网络协议可用。

每个迁移提交只要保持存储格式和业务语义不变，就能靠代码回退恢复旧路径，不需要迁移用户数据。生产运行中不自动 fallback 到旧写链；某个模块迁移失败，就修这个模块或回退该模块的提交，不再加第三套兼容状态。

## P0：业务切片 PoC

P0 在作品（第 1 批）和会话（第 2 批）迁移完成后，用最小的传输验证这套设计是否成立，回答两个问题：

1. Drift watch 转发成远程订阅后，实时更新是否正确，性能是否可以接受？
2. 会话发送和审批能否不依赖页面，经现有 runtime 远程执行？

配对、加密、Relay 和 Protobuf 不影响这两个答案，P0 不实现它们。

P0 也不移植任何移动端视图。“换来源后不改 UI”由各批的测试装配验收证明（同一个 Region 分别接本机装配和测试装配）。Android 只做一个 Debug 诊断页，显示订阅到的作品列表摘要，并提供发送指令和处理审批的最小操作。

```text
macOS（Host）                                   Android（Client）
本机 NovelQueries / 会话命令                      远程 NovelQueries / 会话命令 + Debug 诊断页
        ↑                                                 ↓
   Host 分发 ←  局域网 ws:// 明文 + JSON 编解码器  → Client 订阅表
                （手工地址与共享开发密钥，无配对与加密）
```

| 产出 | 去向 |
| --- | --- |
| T0 第 1、2 批的作品契约与会话命令入口 | 已在 T0 中完成，P0 直接使用 |
| 类型化描述、编解码器接口、Transport 接口、Client 订阅表与 Host 分发骨架 | 保留，后续 T05/T06 在其上实现 |
| 明文 WebSocket Transport、JSON 编解码器实现、手工连接配置 | 丢弃，换成 Noise 安全通道、Protobuf 编解码器和正式配对 |

要丢弃的部分只能放在 Transport 和编解码器接口后面，业务契约、Provider 和界面都不引用它们。P0 代码不进入发布构建的用户入口：开发入口只在 Debug 构建显示，Release 构建不监听端口。

完成标准：

1. Android 诊断页订阅 macOS 上的作品列表，显示作品数量、最近 sequence 和刷新耗时；macOS 上新建或修改作品后，手机在局域网内 1 秒内收到新快照。快照里不含 `contentDatabasePath`。
2. 离开诊断页后 Host 释放对应监听；断开重连后用新的首帧校准。
3. 手机向 macOS 既有会话发送指令，被访问端返回已启动、已排队或拒收；关闭 macOS 聊天页后任务继续。
4. 手机处理一次工具审批，桌面同时可见并只生效一次。
5. 记录作品较多时替换快照的单帧字节数与刷新耗时。第 3 批的章节模块已完成时，再订阅一个长章节的正文并记录同样的数据，作为是否需要增量的依据。

网络风险可以和 P0 并行单独验证，当前阶段暂不实施：两端经 Noise IK 互发加密 echo，分别走局域网和最小 Relay，在大陆和海外网络各测一次。这是 T01～T04 的前期验证，不依赖业务契约。

## 与远程访问的关系

各模块迁移完成后，远程访问要增加的是：业务契约的网络实现、Host 授权与方法白名单、连接和媒体传输。具体分工如下：

- T01 建立 relay 与 peer 层的线协议和工具链，可以与 T0 并行。
- 各业务模块的 `app/v1` schema 与编解码器随 T05、T06 落地。
- T05 在第 2 批的会话命令入口上增加远程命令身份、去重和租约。
- T06 增加远程订阅同步，从第 1 批的作品列表开始，按模块迁移进度接入。
- T08、T09 接入远程来源，补齐移动端的展示差距。

这样 T06 不用再负责第一次把全部 UI 从数据库里拆出来，T08、T09 也不用各自发明数据源接口。具体协议由[业务协议](protocol.md)和[线协议](wire-protocol.md)维护；应用契约不直接等同于网络上开放的权限。

Riverpod 的装配替换和隔离测试用现有机制，参见[官方 Provider 测试文档](https://riverpod.dev/docs/how_to/testing)；不另建依赖注入容器或自定义响应式框架。
