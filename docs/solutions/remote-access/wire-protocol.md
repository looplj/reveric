# WebSocket 线协议与版本演进

> 返回[总览](README.md)。业务语义见[业务协议](protocol.md)，授权见[连接与配对](connection.md)。前半部分定义 MVP 局域网线协议；后半部分为**第二阶段参考草案**，待二期启动时再评审。

## 局域网链路

Android 连接被访问端的 `ws://<address>:<port>/v1/peer`，子协议为 `reveric.peer.v1`。同一条连接承载双方向的 JSON 控制消息与二进制资源块。一次 WebSocket 消息对应一个完整的 JSON 对象或一个二进制块，接收端不依赖底层分片边界。

1. **版本与能力协商**：先交换 `protocolMajor`、`protocolMinor`、`capabilities`、`security` 和大小上限。MVP 只支持 `security: "none"`；主版本不兼容或无法满足最低安全要求时拒绝连接，双方能力取交集。
2. **配对或 Token 鉴权**：新设备发送 `pair.claim` 校验一次性邀请码并等待电脑确认；已配对设备发送 `auth.token` 校验 `deviceId + deviceToken` 和撤销状态。鉴权通过前禁止任何业务方法。未完成鉴权的连接最多 4 个，超时 10 秒关闭（配对确认沿用 5 分钟邀请有效期）。
3. **业务阶段**：鉴权通过后调用 `host.describe`，再建立订阅、发送命令或读取资源。重连产生新连接代次，旧连接的迟到帧失效；订阅重新拉取首帧，写命令不自动重发。

## JSON 控制消息

文本消息使用 UTF-8，按 `type` 区分 `request`、`response` 和 `event`。例如一次已授权的范围读取请求：

```json
{"type":"request","requestId":"r7","method":"media.read","params":{"resource":"asset:a91","version":"v3","offset":0,"length":262144}}
```

请求由注册表按 `method` 选择参数解码器；响应带相同的 `requestId` 和 `result` 或 `error`；事件带 `subscriptionId`、`generation` 和 `sequence`。未知方法、非法类型、越界偏移在分发前拒绝。ID 用字符串，序号、偏移和长度用非负整数。单条 JSON 消息上限 4 MiB，大列表分页。

## 二进制资源块

读取不开句柄。`media.stat` 返回资源的总字节数、MIME 和版本；`media.read` 每次带资源引用、版本和范围，Host 自己打开文件、读完即关。成功直接回复一个二进制 WebSocket 消息，失败回复同一 `requestId` 的 JSON 错误。M2 的聊天附件 `input.write` 反向发送二进制消息，Host 用 JSON 确认。图片、音视频和附件均不转 Base64 塞进 JSON 快照。

| 顺序 | 内容 |
| --- | --- |
| 1 | 4 字节无符号大端整数，表示后面 JSON 头的字节长度（上限 4 KiB） |
| 2 | UTF-8 JSON 头，含 `type`（`media.data` 或 `input.write`）、`requestId`、`offset`、`length`（下载另带 `version`，上传另带 `handle`） |
| 3 | 恰好 `length` 个原始字节，单块上限 256 KiB，尾块可短于请求长度 |

接收端先校验头长度、总长度与字段，再关联待处理请求或上传句柄，拒绝错版本、错偏移或越界块。并行读取按 `requestId` 匹配。取消单次读取调用 `media.cancel(requestId)`，已取消请求的迟到块直接丢弃。详见[媒体访问](views-and-media.md#资源媒体与临时数据)。

## 控制优先与有限并发

发送端使用单一有序写入器，分**控制队列**和**媒体队列**取消息：保留同一会话的事件顺序，每发完一个媒体块先检查并优先发送停止、审批、取消等控制消息。

每连接媒体读取最多 4 个在途块，发送队列上限 4 MiB；接近上限时暂停排入新媒体块，优先为控制消息留出空间。已经写入底层 socket 缓冲的字节不强行插队。

## 协议测试与演进

MVP 用 Dart 编解码器的单元测试覆盖空值与边界整数、未知方法、超大消息、截断二进制块、取消后迟到块和重连代次隔离。新增可选能力通过 `capabilities` 协商，破坏兼容性的变更升级 `protocolMajor`。

---

## 第二阶段：加密与中转（参考草案）

> **状态：参考草案（待二期启动时再评审）。** MVP（M1/M2）不实现以下内容，不引入 Protobuf、Buf、Noise 或任何中转服务。后续二期也会结合 Cloudflare Tunnel 等直连方案一并评估优先级，下文协议字段、工具版本和限额届时按实际情况重新冻结。

### 草案说明

加密层封装原有 JSON 和二进制消息，解密后恢复消息种类和载荷；业务编解码器、播放器和资源接口保持不变。Relay 只处理外层路由、流控和密文。

## 两层协议与代码生成

```text
protocols/remote_access/
  relay/v1/relay.proto          Relay 可见的控制、路由、密文载荷和流控
  peer/v1/secure.proto          两端握手包与加密片结构
  buf.yaml
  buf.gen.yaml
  tools.lock                   固定 Buf、生成器及运行时版本
  fixtures/                    跨语言和双 Relay 行为夹具
```

第二阶段的命名空间为 `reveric.remote.relay.v1` 和 `reveric.remote.peer.v1`。Dart 负责两层，Go 和 TypeScript 只生成 relay 层。业务消息沿用前文的 JSON 和二进制块格式。

| 消费方 | 生成器 | 运行时 | 生成范围 |
| --- | --- | --- | --- |
| Flutter/Dart | `protoc_plugin` 提供的 `protoc-gen-dart` | `protobuf`、`fixnum` | 全部 schema |
| Go Relay | `protoc-gen-go` | `google.golang.org/protobuf` | 只生成 relay schema |
| CF Worker/DO | `@bufbuild/protoc-gen-es` | `@bufbuild/protobuf` | 只生成 relay schema |

生成目录分别为 `lib/shared/services/remote_access/generated/`、`server/relay/internal/protocol/`、`server/cf/workers/relay/src/generated/`。这些是实施时新增的生成输出，不能手工维护字段副本。生成代码提交到仓库，普通 Flutter 构建不要求安装 Go 或 Node。

自建 Go module 定为 `reveric/relay`，relay schema 的 `go_package` 为 `reveric/relay/internal/protocol/relay/v1;relayv1`，生成使用 `paths=source_relative`。Dart 与 TS 保留同样的 `relay/v1` 相对层级；TS 使用 `target=ts`。Go、TS 的生成输入只选 `relay/v1`，不因全部 proto 在同一目录就把业务协议打包到中转。

使用 Buf 的本地插件生成，不要求 BSR 账号或远程生成服务。实施提交同时锁定工具和运行时版本，并提供 `scripts/generate_remote_protocol.sh` 调用本地工具；Dart 插件用 FVM 锁定的 Dart SDK 安装和运行。CI 的协议检查任务使用与 `.fvmrc` 一致的 SDK，遵循现有规则直接使用 CI 安装的 Dart，不要求 FVM。

执行入口为 `buf lint protocols/remote_access`、`buf generate protocols/remote_access --template protocols/remote_access/buf.gen.yaml`，以及脚本封装的版本检查。`buf breaking` 使用 `FILE` 级规则比较最新已发布协议基线；首次发布前以主分支为基线，不能每次把当前改动自身当比较对象。生成后 `git diff --exit-code` 检查对应生成目录。

第二阶段的互通夹具覆盖握手、密文分片、外层 uint64 偏移、窗口、重连和 Host 替换。两种 Relay 均验证转发前后载荷字节一致。

## E2E 加密发生在哪里

```text
设备 A：JSON 或二进制块 → SecureFragment → Noise 加密 → PeerPacket
                    ↓ 放入 RelayFrame.data.payload
          CF DO / Go Relay：只路由 payload 原始字节
                    ↓
设备 B：PeerPacket → Noise 解密 → 重组 → JSON 或二进制块
```

两端各自持有 Noise 私钥。旧设备升级时用原配对身份验证新增的通道密钥，首次配对仍走[扫码和本机确认](connection.md#设备身份和配对)。使用 `Noise_IK_25519_ChaChaPoly_SHA256`，会话密钥由握手派生，不发送给中转。每次新连接重新握手，单个 Host 同时连接多个访问端时，每个 peer channel 独立握手与计数。

外层 WSS 在 CF 或自建代理终止，得到的仍是内层密文。加密局域网连接可直接承载 PeerPacket，无需注册中转路由。Relay 只能看到连接、路由、长度和时序，无法读取命令、经其传输的媒体资源、作品或审批内容。

`PeerPacket.body` 的 oneof（多选一字段，一条消息只设置其中一项）为 `handshake=1` 和 `ciphertext=2`。Handshake 字段为 `context: bytes=1`、`step: uint32=2`、`noise_message: bytes=3`；Ciphertext 字段为 `sequence: uint64=1`、`sealed: bytes=2`。只允许 Noise IK 的两个握手步骤，完成前不接收 Ciphertext。

设备 ID 固定为 UUID。context 的原始字节按顺序拼接：ASCII `reveric.remote/1`、用途 1 字节（配对为 1，正常访问为 2）、客户端随机 nonce 32 字节、访问端 UUID 16 字节、被访问端 UUID 16 字节。该 context 原样作为 prologue；不能重新编码 Protobuf 来生成它。接收端核对用途、自己的设备 ID 及已配对对端身份，不接受连接中的身份替换；step 2 必须带回完全相同的 context。Ciphertext.sequence 必须等于该方向下一个 Noise nonce，首次为 0。

业务消息先标明原始消息种类，再按原始载荷拆成最多 48 KiB 的明文片。每片封装 `SecureFragment(messageId, index, count, data)` 后加密；该封装的总明文也不得超过 48 KiB。接收方逐片校验、解密，重组最多 4 MiB 的业务消息后解码；大资源与视频由多个业务块按范围读取，不把整文件装成一个消息。发送顺序与 Noise 计数一致，不能并发写同一 CipherState（Noise 单方向的密钥与计数状态）。

每连接最多同时重组 8 MiB，超限或 10 秒没有后续片则终止相应连接并重新同步。新连接不恢复旧密文帧，只恢复业务请求核对与资源偏移。篡改、重放或计数不符都失败，不降级明文。

## 外层帧合同

公网入口为 `GET /v1/connect?route=<routeId>`，WebSocket 子协议为 `reveric.relay.v1`。`routeId` 是 32 字节随机注册凭据的 SHA-256，以无填充 Base64URL 表示。它用于在升级连接前确定路由，不承担访问授权。凭据只在升级后的第一条控制帧中传递，不放 URL。

在中转连接上，每个二进制 WebSocket 消息恰好编码一个 `RelayFrame`，不再加 varint-delimited 外包，不接受文本 JSON。健康和能力 HTTP 接口可以返回小型 JSON，不承载业务数据。

`RelayFrame.body` 使用 oneof，固定编号：`register=1`、`registered=2`、`join=3`、`joined=4`、`peer_open=5`、`data=6`、`ack=7`、`close=8`、`error=9`。字段类型和含义如下，生成 schema 时按此合同落地。

| 消息 | 字段及编号 | 语义 |
| --- | --- | --- |
| Register | `owner_token: bytes=1`、`join_digests: repeated bytes=2`、`invitation: bool=3`、`ttl_seconds: uint32=4`、`registration_key: optional string=5` | owner_token 与每个 join digest（join_token 的 SHA-256 摘要）都是 32 字节；join_digests 是该路由当前允许加入的完整集合，每台已配对访问端一项，最多 32 项且不得重复；首次注册验证 SHA-256(owner_token) 等于 URL routeId；部署密钥仅在配置了注册限制时使用 |
| Registered | `host_connection_id: string=1`、`expires_at_ms: uint64=2` | 接收 Host 的唯一连接代次及路由期限 |
| Join | `join_token: bytes=1` | SHA-256(join_token) 必须属于已存 join_digests；Host 离线时拒绝 |
| Joined / PeerOpen | `channel_id: string=1`、`host_connection_id: string=2`、`window_bytes: uint32=3` | Relay 为本次 Client 分配随机 channelId，向两侧通知；之后开始端到端握手 |
| Data | `channel_id: string=1`、`offset: uint64=2`、`payload: bytes=3` | payload 是原样转发的 PeerPacket；offset 按当前方向已发送的 payload 字节累计 |
| Ack | `channel_id: string=1`、`consumed_bytes: uint64=2` | 接收方累计消费到的 payload 字节数，不是增量信用 |
| Close | `channel_id: string=1`、`code: uint32=2` | 关闭单个 peer channel；Host 控制连接仍可服务其他 peer |
| Error | `code: RelayErrorCode=1`、`channel_id: string=2` | 机器可判断的固定枚举，不包含业务错误或业务正文 |

ID 使用 UUID 字符串，枚举 0 统一为 `UNSPECIFIED`，未设置 oneof 拒绝。控制帧上限 4 KiB，Data 帧上限 64 KiB；它们与业务载荷 4 MiB 重组上限是不同层次的限制。

`RelayErrorCode` 固定为 `UNSPECIFIED=0`、`INVALID_FRAME=1`、`UNAUTHORIZED=2`、`HOST_OFFLINE=3`、`HOST_REPLACED=4`、`VERSION_UNSUPPORTED=5`、`LIMIT_EXCEEDED=6`、`ROUTE_EXPIRED=7`、`STORAGE_UNAVAILABLE=8`。`SecureFragment` 字段编号为 `message_id: string=1`、`index: uint32=2`、`count: uint32=3`、`data: bytes=4`、`kind: enum=5`（JSON 或二进制块），同一消息各片的 kind 必须一致。index 从 0 开始，同一个消息的 count 固定，不能跨不同 channel 重组。

## 注册、重连与关闭

新 WebSocket 为 `unbound`，最多 10 秒内提交 Register 或 Join。完成注册或加入前不接收 Data。首次 Register 由 owner_token 的散列绑定 routeId，保存 join_digests 后才回复 Registered；已存在路由必须验证原 owner 摘要，不能由 Join 凭据接管。

一个路由只有一个活动 Host 控制连接，可同时承载最多 8 个 Client。合法新 Host 替换旧 Host 时生成新 hostConnectionId，关闭旧 Host 和所有旧 peer channel，客户端重新加入并重新握手，不将旧密文转给新 Host。旧连接的迟到 close 事件只能清理自己的 ID，不能删除新连接。

同一个已注册 Host 在原连接再次发送 Register 时，以新的 join_digests 整体替换旧集合，不替换自身；其他连接发 Register 才触发替换。集合替换持久化成功后才回复 Registered；不再属于集合的 digest 所加入的活动 channel 立即以 Close 和 `4401` 关闭，因此 Client 附件需记录本次加入使用的 digest。配对邀请使用独立 routeId，期限最多 300 秒，到期关闭并删除邀请路由元数据。普通路由最长保留至最后一次 owner 注册后 30 天；在线 Host 每 24 小时在原连接续期一次。期限由 Relay 时钟计算，不接受客户端任意远期时间。

撤销设备由 Host 的固定公钥信任记录决定，Relay 不理解设备身份，只按 digest 集合准入。每台访问端持有独立的 join_token，撤销时 Host 从集合中移除对应 digest，其余访问端不受影响；即使 Relay 更新失败，Host 仍在 Noise 握手后拒绝已撤销设备。变更中转或轮换 owner 凭据按重新配对处理。Relay 注册凭据和 Noise 私钥各自负责不同边界，不混用。

应用关闭码：`4400` 非法帧，`4401` 凭据错误，`4404` Host 离线，`4409` Host 被替换，`4410` 版本不支持，`4429` 资源限额；正常断开使用 `1000`，服务重启使用 `1012`。单 peer 错误优先通过 Close 通知双方，不关闭其他正常 peer。

## 流控与存活

每个 channel、每个方向初始发送窗口为 1 MiB。吞吐上限约为窗口除以往返时延，按 200 ms 估算约 40 Mbps，满足常见视频码率；该值是工程初值，按实网测量调整。发送下一帧前必须满足 `sentBytes + nextPayloadBytes - consumedBytes <= windowBytes`，不能只检查已有未确认字节。接收方接受每个片并释放传输占用后，按累计值发送 Ack；重复 Ack 无效，倒退值忽略，超过已转发字节数的 Ack 拒绝。不要等整个 4 MiB 消息组完才 Ack，否则会与窗口形成死锁。

Relay 也核对窗口，违规关闭该 channel。DO 不缓存等待发送的媒体队列：只在有信用时转发，信用不足由源端暂停生产。源端最多保留 4 MiB 待发送内容；控制和取消操作优先于新的媒体读取。此机制不依赖 Cloudflare 未提供的 Node `bufferedAmount` 行为。

优先调度发生在明文分片进入 CipherState 之前，所有加密及发送经过同一个有序写入器。已加密的帧不得插队或重排；收到停止请求后，只能停止生成尚未进入写入器的媒体片，不能通过重排密文破坏 Noise 计数顺序。

普通网络存活使用 RFC WebSocket Ping/Pong，避免应用层定时器持续唤醒空闲 DO；访问端正在使用远程工作区时，再通过加密的 Host 探测核对执行进程是否响应。每 30 秒检查、连续 3 次无回应失联，恢复前台立即探测。Ping 成功只表示当前网络连接可用，不等于 Agent 任务成功。
