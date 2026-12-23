# 设置、本地存储与平台权限

> 返回[方案总览](README.md)。任务状态只在总览的[实施任务](README.md#实施任务)维护。

## 本地存储与升级

按数据性质分别存放：单值配置放 `app_settings`，配对设备记录与访问端 `deviceToken` 存主库表（与现有 AI 供应商 API Key 存储方式一致，不引入 `flutter_secure_storage`）。访问端不保存远端作品数据库副本。

### 配置与凭据

| 位置 | 内容 |
| --- | --- |
| `app_settings` 键 `remote_access.settings.v1` | 接入开关、本机显示名称、局域网发现开关、最近成功的监听端口 |
| `app_settings` 键 `remote_access.identity.v1` | 本机远程访问 `deviceId`（UUID，独立生成，不复用匿名上报的 `DeviceIdService`） |
| 主库表 `remote_access_clients` / `remote_access_hosts` | 已配对设备列表、被访问端保存的 `token_hash`、访问端保存的 `token` 与局域网候选地址 |

配置、设备 ID 和配对记录不随作品导出或备份复制到另一设备。

### 新增表（MVP）

两张表放在主库 `AppDatabase`，仅包含 MVP 实际需要的列，**不提前预留第二阶段的公钥或 Relay 空列**（二期按常规 Drift migration 补列）。时间列按项目规则使用 `dateTime()`，`revoked_at`、`deleted_at` 沿用既有 `NOT NULL DEFAULT 0` 写法；哈希使用无填充 Base64URL 文本；JSON 列使用 `type_converters.dart` 中的 `TypeConverter`。

**`remote_access_clients`：允许访问本机的设备（被访问端）**

| 列 | 类型 | 说明 |
| --- | --- | --- |
| `device_id` | TEXT，主键 | 访问端设备 ID |
| `display_name` | TEXT，默认空 | 配对时的设备名称 |
| `platform` | TEXT，可空 | 展示用平台标识 |
| `token_hash` | TEXT | 该设备 `deviceToken` 的 SHA-256 摘要（无填充 Base64URL） |
| `paired_at` | INTEGER | 本次配对确认时间 |
| `last_seen_at` | INTEGER，可空 | 最近一次鉴权成功时间 |
| `revoked_at` | INTEGER，默认 0 | 撤销时间；非 0 即拒绝该设备 |
| `created_at` / `updated_at` | INTEGER | 既有时间戳写法 |

撤销只更新 `revoked_at`，保留记录供设置页展示。同一设备重新配对时更新 `token_hash` 与 `paired_at` 并将 `revoked_at` 置回 0。表规模很小，不建额外索引。

**`remote_access_hosts`：本机可以访问的设备（访问端）**

| 列 | 类型 | 说明 |
| --- | --- | --- |
| `device_id` | TEXT，主键 | 被访问端设备 ID |
| `display_name` | TEXT，默认空 | 被访问端名称 |
| `token` | TEXT，可空 | 该被访问端签发的 `deviceToken`；撤销或移除设备时清空为 `null` |
| `lan_candidates` | TEXT，`StringListConverter` | 二维码候选与最近成功的局域网地址，按最近成功排序 |
| `paired_at` | INTEGER | 配对完成时间 |
| `last_connected_at` | INTEGER，可空 | 最近一次连接成功时间 |
| `revoked_at` | INTEGER，默认 0 | 收到 `peer_revoked` 或 Token 失效时置位，停止自动重连 |
| `created_at` / `updated_at` / `deleted_at` | INTEGER | 用户移除设备时软删除 |

用户移除设备时软删除该行并将 `token` 置为 `null`。再次扫码配对同一台设备时恢复原行（`deleted_at`、`revoked_at` 置回 0），更新新 `token` 和候选地址。

### 仅内存状态

命令去重缓存由 Host 进程持有，断线保留，进程退出后清空。订阅表、未提交的上传暂存句柄和远程视图快照随连接或进程结束释放。未发送的聊天草稿与本机聊天一致，仅存内存。

### 数据库迁移

新增两张表须提升主库 `schemaVersion` 并编写 migration。实施前按最新正式发布 tag 核对当前 schema 是否已发布，补齐从受支持正式版直接升级的 migration 回归测试。本方案不新增业务数据硬删除；设置键不存在时远程访问默认关闭，已有 IM 设置保持原样。

## 平台权限与验收前提

- **macOS**：核对 `DebugProfile.entitlements` 和 `Release.entitlements` 中的 `com.apple.security.network.server`（当前 Release 缺失，须补齐）；核对 `Info.plist` 中的 `NSLocalNetworkUsageDescription` 与 `NSBonjourServices`（`_reveric._tcp`）以及用户拒绝本地网络权限后的明确提示。
- **Windows**：首次监听局域网端口会触发防火墙提示，验收覆盖用户拒绝、公用/私用网络切换与 mDNS 不可用时的手工地址回退。
- **Android**：
  - 按需请求相机权限（扫码），拒绝后支持手工粘贴配对内容；核对局域网发现/组播权限。
  - **明文网络配置说明**：Dart `dart:io` 的 `WebSocket` 直接走原生 socket，不受 Android `network_security_config.xml` 限制；M2 引入 ExoPlayer 访问手机本机代理时，`network_security_config.xml` 只需对 `127.0.0.1` 单独放行明文，**不全局开启 `cleartextTrafficPermitted="true"`**。

MVP 不阻止电脑休眠，也不启动操作系统常驻后台服务。休眠或断网时提示设备不可达，唤醒后重连。

## 升级、关闭与回退

- 应用升级保留既有 IM、作品和会话数据，远程访问默认关闭，开启后才生成 `deviceId` 与监听端口。
- 关闭远程访问时立即停止监听、撤下 DNS-SD 广播、断开远程连接与资源读取；已接收的 Agent 任务按本机规则继续运行。
- 停用时优先关闭接入开关，保留表结构与业务数据，不删除作品或会话。

---

## 第二阶段：中转部署与成本（参考草案）

> **状态：参考草案（待二期启动时再评审）。** MVP（M1/M2）仅运行于局域网，无服务端部署、无云费用。

### Relay 部署合同

第二阶段可选的跨网路径包括 `DirectTransport`（如 Cloudflare Tunnel）和 `RelayTransport`（官方 [CF DO 草案](cloudflare-relay.md) 与 [Go 自建草案](self-hosted-relay.md)）。两种 Relay 共用[线协议二期草案](wire-protocol.md#第二阶段加密与中转参考草案)，仅转发密文与路由元数据，不持久化作品、会话或媒体。

### 运行成本参考（2026-11-02 口径，付费前需重新核对）

| 成本项 | 参考口径 | 说明 |
| --- | --- | --- |
| Cloudflare Workers Paid | $5/月起，含请求与 CPU 额度 | 官方 Relay 基础费 |
| Durable Objects | 含 100 万请求、40 万 GB-s；超额 $0.15/百万请求、$12.50/百万 GB-s；WebSocket 入站 20 条折算 1 请求 | WebSocket Hibernation 降低空闲时长计费；视频和长流保持 DO 活跃 |
| 自建 Go Relay | VPS 租金与出口流量费 | 独立于官方服务 |

参考来源：[Workers 定价](https://developers.cloudflare.com/workers/platform/pricing/)、[Durable Objects 定价](https://developers.cloudflare.com/durable-objects/platform/pricing/)、[WebSocket Hibernation](https://developers.cloudflare.com/durable-objects/best-practices/websockets/)。
