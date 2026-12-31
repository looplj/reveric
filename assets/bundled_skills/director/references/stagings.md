# 导演文档编辑

导演操作统一使用 `Run stagings`。按剧情安排调度时，读取本次剧情依据和目标导演台摘要；按参考图搭独立场景时，读取参考图和目标导演台摘要，无需预读无关正文。不要用 `Read /stagings/...` 读取导演台。先确定要表达的空间关系与镜头职责，再选择所需的站位、姿势和运动。

## 主要用途与制作粒度

导演台用于安排人物站位、朝向、前后遮挡、关键姿势、整体运动、机位、运镜与切镜：实时视口适合快速检视构图与调度预演，离线渲染提供路径追踪光影、景深与真实金属反射，可将已编排的场景输出为 1080p/4K 高清静帧或视频。

用户要求“搭导演台”或“做一场预演”时，默认先把空间关系、运动方向和镜头节奏表达清楚。按镜头需要选择粒度：构图用站位与静态姿势；动态调度再加起止位置、运动路径、运镜和切镜；需要表达姿态变化时才补少量完整姿态关键帧。不要默认把整场戏拆成逐关节的精细表演，也不要为补齐正文描写自行制作呼吸、表情或特效动画。

静态动作使用姿势预设。普通路径只移动人物，走路或跑步需要用 `perform_actor` 同时编排步态。自动走位按占地避开布景和起始帧道具，动态群演沿布设的路线往返。检查人物之间的穿插、支撑物接触和地面高度。持物用骨骼挂载，接触可测距，手指握合、碰撞响应和 IK 需另行编排。

按站位、遮挡、运动终点和构图选择素材。可组合内置 GLB、本机导入或生成的道具和程序化布景。连续肢体表演使用内置演员，定制武器、护具或配饰可建静态道具并挂载到骨骼；静态道具不带骨骼，不要用切换多件静态模型代替连续表演。精细外观、表情和特效交给后续生成。需要影视精雕资产或更精确动作参考时，说明能力边界和所需外部素材，不把静态姿势或整体位移说成完整动作。

验收以镜头中能看懂人物关系、关键姿势、运动方向和切镜意图为准。简化不能导致主体意外出画、支撑物悬空或关键关系不可见；交付时说明实际做了哪些调度、哪些表演细节留给后续生成。

## 查询能力与现有内容

调用格式为 `{"command":"stagings","subcommand":"操作名","options":{...}}`。下表列出导演文档的 options；导演命令需要剧本或画布作品与当前会话的媒体操作能力。

| subcommand | 必填 options | 可选 options 与行为 |
|---|---|---|
| `schema` | 无 | options 使用空对象；返回文档结构、单位、范围、控制规则与 commands 参数 |
| `presets` | 无 | `catalog`、`ids`。场景模板 `locations` 和单件素材 `assets` 支持 `query`、`group`、`offset`、`limit` |
| `list` | 无 | options 使用空对象；返回目录，不含 document |
| `create` | 无 | `title`、完整 `document`；省略 document 创建空白工程 |
| `duplicate` | `staging_id` | 可选 `title`、`expected_version`；深拷贝整份导演文档并重映射内部引用为新文档 |
| `read` | `staging_id` | `view` 可选 `summary` 或 `full`，默认返回工程摘要 |
| `read-collection` | `staging_id`、`collection` | `view` 可选 `summary` 或 `full`、`offset`、`limit`，默认返回一页资源摘要 |
| `read-object` | `staging_id`、`collection` | 集合单项必传 `object_id`，仅轨道可加 `frame`。环境和灯光无需对象 ID |
| `apply` | `staging_id`，以及 `edits`、`commands` 至少一种 | 局部原子修改，不接受 document 或 title |
| `write` | `staging_id`、完整 `document` | 整份替换，不接受 edits、commands 或单独 title |
| `restore` | `staging_id`、`version` | version 为非负整数历史快照版本，整份替换 |
| `remove` | `staging_id` | 被引用的导演文档不可删除 |
| `inspect` | `staging_id`、`checks` | 只读检查指定骨骼或道具的接触时机和间隙 |
| `sample` | `staging_id`、`frames` | 1–16 个整数帧，可以包含可编辑终点 |
| `frames` | `staging_id`、`frames` | 1–16 个整数帧；`camera_mode=sequence` 默认按切镜，fixed 必须传 `camera_id` |
| `preview` | `staging_id` | 刷新画布预览 |
| `render` | `node_id` 或 `staging_id` 二选一 | 桌面本机离线渲染高清静帧或整段视频，可选 `kind`、`expected_version`、`frame`、`camera_id`、`resolution`、`samples`、`fast`、`transparent` |
| `export` | `node_id` 或 `staging_id` 二选一，可选 `expected_version` | 按切镜序列导出整段预演为关联视频节点 |

从当前工作区的 `staging_id`、画布导演节点的 `ref_id` 或 `list` 条目的 `id` 取得导演台 ID。三个读取命令的 `options.id` 都是 `staging_id` 的别名。读取内部资源时把资源 ID 填入 `object_id`，不要用人物目录 ID 代替场内人物实例 ID。

- 先用 `read`。摘要含 `id/title/version`、`document_id`、默认机位、帧率、时长、输出设置、`has_world` 和 `collection_counts`。六个同名数组各列前 50 项，包含人物和道具的名称、类型和可选的 `set_dressing` 标记、机位名称、轨道目标和属性及关键帧数、路径和运镜的时间范围、切镜帧号与字幕。只有 `view=full` 会返回完整 `document`。
- `read-collection` 的 `collection` 取 `objects`、`cameras`、`tracks`、`motion_paths`、`camera_moves` 或 `camera_cuts`。`entries` 每项直接是资源摘要或完整资源，`view=full` 也按页返回。默认 `offset=0`、`limit=50`，每页最多 200 项。查看 `total`，若 `has_more=true`，沿用相同条件并将 `next_offset` 传给下一次的 `offset`。跨页时核对 `version`，版本变化后重新读取。
- `read-object` 直接返回单项字段，资源标识取 `id`。查轨道上的某个关键帧时用 `collection=tracks`、轨道的 `object_id` 和整数 `frame`。只返回该帧已有的关键帧，查询插值状态用 `sample`。
- 查完整布景用 `collection=world`，尚无环境时 `value` 为 null。查灯光用 `collection=lighting`（也接受 `light`）。这两项从 `value` 读取，都省略 `object_id` 和 `frame`。
- `frames` 同步返回带帧号的图片拼图，不保存到素材或画布。

编辑完整文档或需要核对字段时查询 `schema`，了解文档、姿态、属性、路径、机位目标、运镜与切镜的字段、类型、单位、范围和控制规则。选景直接查 `presets`，无需先读取完整 `schema`。

`presets` 从 `entries` 取列表，默认每项含分类 `catalog` 和 `id`。传 `catalog=props|poses|cameras|moves` 只查询该类，再传非空 `ids` 数组获取指定条目的详情。`ids` 必须配合 `catalog`，未知分类或 ID 会报错。姿势详情的 `variants` 数组同时返回各人物模型的 `geometry_key` 和完整 `pose`，查询不传模型参数。机位详情仍只有 ID。

`create` 新建独立工程，不传 `staging_id`，省略 `document` 时从空白工程开始。`create`、`duplicate`、`write`、`restore` 成功后返回 `id/title/version`、`document_id` 和 `default_camera_id`。后续操作用返回的 `id` 作为 `staging_id`。复制后通过摘要或集合页获取新的内部资源 ID。`create` 与 `duplicate` 只保存独立导演文档，不会自动放到画布上；需要放上画布（或随后执行 `render`/`export`）时，按当前作品的制作画布附件创建 `type=staging`、`ref_type=staging`、`ref_id={staging_id}` 节点，挂载后再调用 `preview` 刷新卡片预览。

## 编辑与原子批次

局部修改用 `apply`，整份替换用 `write`。

`apply` 只接收 `staging_id`、局部资源 `edits` 和编辑命令 `commands`；后两者至少提供一种，不接收 `document` 或顶层 `title`。先合并所有 `edits`，再按顺序执行 `commands`；整个请求成功才保存，失败不留下部分修改。未涉及的内容保持原样，无需重传 `motion_paths`、`camera_moves` 等集合。批次命令字段由 `schema.commands` 查询。成功返回 `ok/id/title/version` 与按各自输入顺序排列的 `edit_results`、`command_results`，没有对应操作时为空数组，不返回 `document`。需要验证保存内容时按 `edit_results` 中的集合和 ID 用 `read-object` 核对单项。

`write` 只接收 `staging_id` 和完整 `document`，不接收 `edits/commands`。先用 `read` 传 `view=full` 取得完整 `document` 再替换，保留文档和内部资源 ID，以及所有必填字段；没有运动路径或运镜时，`motion_paths` 和 `camera_moves` 也必须显式写 `[]`。已有内容不能为了补齐字段直接清空。`create` 若显式传入 `document`，同样要求完整；省略则创建空白文档。

- `edits` 是对象数组，每项用 `op` 指定 `create/write/remove`，用 `collection` 指定集合、`id` 定位资源、`data` 提供字段。新资源用 `create`；已有资源用 `write`，它不会创建不存在的资源。创建时优先省略 `id`，从 `edit_results` 按输入顺序取得实际 ID。只有同批需要引用新资源时才显式指定未占用的 UUID，避免跨批复用编号。修改只传需要改动的字段。编辑 tracks 中的单个姿态或属性键时，额外传 `frame` 定位该键。
- `commands` 复用编辑器的行为。`set_key` 按 `target_id/property/frame` 新建或更新键，不必先创建轨道；未提供 `easing` 时保留当前键的缓动。`remove_key` 删除末键时移除轨道。
- 文档级修改也用命令：`set_title` 传 `title`；`set_duration` 传 `duration_frames`，缩短后存在越界动画时拒绝，不自动裁剪；`set_output` 传完整 `output`（width、height、background 及可选 aspect_mode，宽高须符合 `schema.output_sizes`），只替换输出设置。主光、环境强度和道具发光强度用 `set_base/set_key`。
- `set_base` 只改没有动画控制的基础属性。有动画时用属性键，不能改一个最终又被动画覆盖的基础值。

例如创建一个立方体道具，由接口生成 ID：

```json
{
  "command": "stagings",
  "subcommand": "apply",
  "options": {
    "staging_id": "{staging_id}",
    "edits": [
      {
        "op": "create",
        "collection": "objects",
        "data": {
          "kind": "prop",
          "name": "占位箱",
          "geometry_key": "prop.cube.v1",
          "position": [0, 0, 0],
          "rotation": [0, 0, 0, 1],
          "scale": [1, 1, 1],
          "color": "#B7A48B",
          "pose": "none",
          "visible": true
        }
      }
    ]
  }
}
```

成功后从 `result.edit_results[0].id` 取得新对象 ID，再用它修改位置：

```json
{
  "command": "stagings",
  "subcommand": "apply",
  "options": {
    "staging_id": "{staging_id}",
    "edits": [
      {
        "op": "write",
        "collection": "objects",
        "id": "{object_id}",
        "data": {"position": [2, 0, 0]}
      }
    ]
  }
}
```

`scale` 是 `[x,y,z]` 三轴缩放，分量至少 0.1。演员必须等比且不超过 10 倍。道具可非等比，基础值与动画键均可超过 10 倍，按实际尺寸设置。不要用 0 或 0.01 表示隐藏；隐藏和出现使用 `visible`，对应动画键使用 `hold`。

批次失败表示其中所有改动均未保存。重试前核对错误与当前内容，重新提交该批尚未完成的改动；不能只补一个修正项就认为整批已完成。参数不完整的调用未执行，需要重新提交合法调用。大量动画按独立动作阶段分批，前批成功后再继续；相互依赖的创建、引用和引用修复留在同一批，不反复重写整份大文档。

删除对象会移除其专属控制；默认机位、切镜和其他机位的注视引用必须在同批 `edits` 中显式处理。整份替换前必须用 `read` 传 `view=full`，保留文档和内部资源 ID，不用局部列表拼出完整文档。写后回读并核对无关内容和引用。

修改自动保存并同步打开的导演台。同轮对话保留修改前历史快照；`restore` 使用实际快照版本替换整份文档。用户与 Agent 同时编辑同一字段时以后写入为准。

## 采样与画面检查

需要核对接触时用 `Run stagings inspect`。例如检查手掌与道具的间隙，传 `checks:[{"from":{"actor_id":"{actor_id}","bone":"rightHand","offset":[0,0.08,0]},"to":{"object_id":"{prop_id}"},"frame":48}]`。每次 1–12 项。两端均可用骨骼锚点（可加局部偏移）或道具定向包围盒，匕首、单手剑和弯长刀可加 `part:"blade"` 只检查刃身包围盒。每项前后帧窗 `before/after` 默认各 2，最多各 12，`tolerance_m` 默认 0.05 米。

按请求顺序读取 `checks`。目标帧在容差内为 `on_time`，前后窗命中为 `early/late`，未命中为 `miss`，目标隐藏或采样不足且未命中为 `unconfirmed`。核对 `target_gap_m`、最近样本 `closest_frame/gap_m`、从前者指向后者的世界偏差 `delta_m` 和 `incomplete`。仅检查显式可见对象，帧间加密采样不能证明网格相交、镜头可见或碰撞响应。

`sample` 按请求顺序返回 `samples[]`。每帧先查 `diagnostics`，有错误时只返回帧号和诊断。成功帧的 `objects` 与 `cameras` 都是数组，含采样后的姿态与机位参数。当前机位直接取 `sample.effective_camera` 和 `sample.effective_camera_id`，指定机位用 `sample.cameras.find(c => c.id === cameraId)`。按关键姿势、运动起止、切镜前后和终点抽样，涉及接触关系时补查对应帧。随机读取不改变播放状态。

`frames` 按关键姿势、接触、运动起止和切镜前后选取最多 16 帧（4×4），返回带帧号和机位标注的拼图。交付前必须用它检查主体是否出画、支撑物是否落地、接触关系是否可见；`sample` 用于核对数值，不能代替看图。

完成编辑与检查后调用一次 `preview` 刷新画布第 0 帧切镜序列图片。保存不会自动刷新画布；生成失败时说明实际状态，不能把已保存说成已更新预览。

## 交付

用户要快速导出视口预演时，用 `Run stagings export` 按切镜序列导出整段。用户要验收高保真材质、布光、金属反射或输出高清静帧/视频时，在桌面本机工作区用 `Run stagings render`，先用 `frames` 确认构图和切镜。

- 高清静帧用 `kind=still`（默认），`frame` 默认 0。例如 `{"node_id":"{node_id}","expected_version":3,"frame":48,"resolution":"2160p","samples":32}`。
- 高清视频用 `kind=video`，不要传 `frame`。例如 `{"node_id":"{node_id}","expected_version":3,"kind":"video","resolution":"1080p","samples":10}`。渲染引擎按工程帧率逐帧渲染整段动画，编码为 MP4。结果中的 `fps` 和 `frame_count` 可用来核对时长。
- 两种渲染都默认按切镜选机位。指定 `camera_id` 时只使用该机位，保留其运镜。分辨率选 `1080p`（默认）或 `2160p`，保持画幅比例，长边最多 4096 像素。每像素采样 1–64 次，默认 10 次。提高采样数能减少噪点，也会增加每帧的渲染时间。
- `fast=true` 用快速光栅化检查构图和节奏，省略景深模糊、运动模糊和雨雪。定稿检查光影时用默认的光线追踪。
- 静帧可设 `transparent=true` 输出透明 PNG，保留环境照明，隐藏天空、环境雾、背景图、纯色背景和默认棚拍地板。显式地面、地形和其他实体仍会出现在画面中。视频不支持透明。两项开关默认均为 false。

离线渲染根据每帧的几何、姿态、灯光和材质重新计算，布光和景深与视口会有差异。各贴图需要共用一套 UV，金属度贴图取均值，独立遮蔽和发光贴图不参与渲染；场景须有可见几何，同一图元不能含非均一顶点色。本机离线渲染全局同时仅运行一个任务，并发占用与渲染超时都会返回 `error_code="resource_exhausted"`（结合 `error` 区分占用与超时），应等待当前任务完成后再发起下一次。遇到不支持的网格或纹理，说明原因，不要将预演或截图当成高清渲染结果。

`render` 和 `export` 都需要画布上的导演台节点。从制作画布读取 `node_id`，或从导演台上下文取得 `staging_id`。同一工程关联多个节点时，指定 `node_id`。需要锁定版本时，将 `read` 返回的 `version` 填入 `expected_version`。用返回的 `run_id` 按「媒体处理与剪辑」的后台任务附件等待终态或完成通知，成功后用 `result.output.node_id` 或 `result.output.node_path` 引用新节点。后续合成用 `result.output.asset_id`。

独立文档用 `remove` 删除；仍被制作节点引用时需先处理引用。
