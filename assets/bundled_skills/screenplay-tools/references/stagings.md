# 导演文档编辑

导演操作统一使用 `Run stagings`。按剧情安排调度时，读取本次剧情依据和目标导演文档；按参考图搭独立场景时，读取参考图和目标导演文档，无需预读无关正文。先确定要表达的空间关系与镜头职责，再选择所需的站位、姿势和运动。

## 主要用途与制作粒度

导演台用于安排人物站位、朝向、前后遮挡、关键姿势、整体运动、机位、运镜与切镜，输出构图静帧或白模预演，供后续图片／视频生成参考。

用户要求“搭导演台”或“做一场预演”时，默认先把空间关系、运动方向和镜头节奏表达清楚。按镜头需要选择粒度：构图用站位与静态姿势；动态调度再加起止位置、运动路径、运镜和切镜；需要表达姿态变化时才补少量完整姿态关键帧。不要默认把整场戏拆成逐关节的精细表演，也不要为补齐正文描写自行制作呼吸、表情或特效动画。

静态动作使用姿势预设。普通路径只移动人物，走路或跑步需要用 `perform_actor` 同时编排步态。自动走位按占地避开布景和起始帧道具，动态群演沿布设的路线往返。检查人物之间的穿插、支撑物接触和地面高度。没有通用物理碰撞、自动握持或 IK 解算。

按站位、遮挡、运动终点和构图选择素材。可组合内置 GLB、用户已导入的模型和程序化布景。精细外观、表演和特效交给后续生成。需要更精确的动作参考时，说明能力边界和所需外部素材，不把静态姿势或整体位移说成完整动作。

验收以镜头中能看懂人物关系、关键姿势、运动方向和切镜意图为准。简化不能导致主体意外出画、支撑物悬空或关键关系不可见；交付时说明实际做了哪些调度、哪些表演细节留给后续生成。

## 查询能力与现有内容

调用格式为 `{"command":"stagings","subcommand":"操作名","options":{...}}`。下表列出 options；导演命令需要剧本或画布作品与当前会话的媒体操作能力。

| subcommand | 必填 options | 可选 options 与行为 |
|---|---|---|
| `schema` | 无 | options 使用空对象；返回文档结构、单位、范围、控制规则与 commands 参数 |
| `presets` | 无 | `catalog`、`ids`。场景模板 `locations` 和单件素材 `assets` 支持 `query`、`group`、`offset`、`limit` |
| `list` | 无 | options 使用空对象；返回目录，不含 document |
| `create` | 无 | `title`、完整 `document`；省略 document 创建空白工程 |
| `duplicate` | `staging_id` | 可选 `title`、`expected_version`；深拷贝整份导演文档并重映射内部引用为新文档 |
| `read` | `staging_id` | `collection`、`id`、`frame`；frame 仅用于 tracks 且必须同时传 id |
| `apply` | `staging_id`，以及 `edits`、`commands` 至少一种 | 局部原子修改，不接受 document 或 title |
| `write` | `staging_id`、完整 `document` | 整份替换，不接受 edits、commands 或单独 title |
| `restore` | `staging_id`、`version` | version 为非负整数历史快照版本，整份替换 |
| `remove` | `staging_id` | 被引用的导演文档不可删除 |
| `sample` | `staging_id`、`frames` | 1–12 个整数帧，可以包含可编辑终点 |
| `frames` | `staging_id`、`frames` | 1–16 个整数帧；`camera_mode=sequence` 默认按切镜，fixed 必须传 `camera_id` |
| `preview` | `staging_id` | 刷新画布预览 |
| `export` | `node_id` 或 `staging_id` 二选一，可选 `expected_version` | 按切镜序列导出整段预演为关联视频节点 |

`read` 的返回结构随读取范围区分：

| options 中的读取范围 | 返回内容 |
|---|---|
| 只有 `staging_id` | `id/title/version/document`，完整文档在 `document` |
| 加 `collection` | `staging_id/version/entries`，每项为 `{id, data}`，资源字段在该项 `data` |
| 再加 `id` | `staging_id/version/id/data`，单项资源在 `data` |
| tracks 单项再加 `frame` | `staging_id/version/id/frame/data`，该帧属性键在 `data` |

collection 可选 `objects/cameras/tracks/motion_paths/camera_moves/camera_cuts`。集合查询用 `result.entries.map(entry => entry.data)` 取得资源，不从 `result.data` 读取整个集合。`frames` 同步返回带帧号的图片拼图，不保存到素材或画布。

编辑完整文档或需要核对字段时查询 `schema`，了解文档、姿态、属性、路径、机位目标、运镜与切镜的字段、类型、单位、范围和控制规则。选景直接查下节的 `presets`，无需先读取完整 `schema`。

`presets` 默认只返回道具、姿势、机位和运镜的 ID 目录。传 `catalog=props|poses|cameras|moves` 只查询该类，再传非空 `ids` 数组获取指定条目的详情。`ids` 必须配合 `catalog`，未知分类或 ID 会报错。姿势详情的 `variants` 数组同时返回各人物模型的 `geometry_key` 和完整 `pose`，查询不传模型参数。机位详情仍只有 ID。

从当前工作区上下文的 `staging_id` 或制作画布导演节点的 `ref_id` 定位导演台，用 `Run stagings read` 读取 `version` 和完整 `document`。读取、编辑、恢复、采样、预览或删除已有导演台时，包括重试，都必须携带真实 `staging_id`。`schema`、`list` 不接受参数，使用空 `options`；`create` 新建独立文档，不传 `staging_id`。省略 `document` 时从空白工程开始，选景另用 `load_location`。

`read` 可按 `collection` 读取对象、机位、属性轨、路径、运镜或切镜，再按 `id` 读取单项；读取某个属性键时传轨道 `id` 和 `frame`。身份来自实际返回值，不能用人物目录 ID 代替场内人物实例 ID。

## 布景和环境

只查场景名称、说明或推荐选景时，直接用 `Run stagings presets` 指定 `catalog=locations`，无需创建或读取工程。用中文片场名、地点词、说明中的动作或戏份搜索，空格分隔的词需要同时命中。例如查客栈里适合拍对话的场景。

```json
{"command":"stagings","subcommand":"presets","options":{"catalog":"locations","query":"听风客栈 文戏","limit":3}}
```

读取 `locations` 当前页的中文名 `name`、场景说明 `description`、分组 `group/group_name` 和戏份 `types`（打戏 `action`、文戏 `dialogue`、感情戏 `romance`）。按需从 `groups` 取分组 ID 传给 `group`。默认返回 8 条，`limit` 范围 1–50。需要更多候选时用 `next_offset` 作为下一次的 `offset`。已知 ID 时只传 `catalog=locations` 和 `ids`（1–50 个），可查是否沿用时刻和天气 `preserves_environment`。只想加单件模型时查 `catalog=assets`。

搭景前先读现有 `world` 和 `objects`。仅当 `world.items` 为空（含尚无 `world`）且没有 `set_dressing:true` 的道具时，才可在 `Run stagings apply` 的 `commands` 中使用 `load_location`。把选中条目的 `id` 传给 `preset`，例如上例命中前堂后用 `{"op":"load_location","preset":"inn_hall"}`。载入会展开地面物件和路线，添加可编辑的模板道具，保留其他道具。需要自定天气或时刻时，在载入后执行 `set_world`。已有布景按实际 ID 局部调整，地面物件用下列命令，道具用 `edits` 编辑 `objects`。禁止先清空布景绕过限制。

坐标为米，`world.items` 用地面 `[x,z]`，道具、演员和机位用 `[x,y,z]`。场景结构见 `schema.document.properties.world`，几何预算和分类见 `schema.world_layout`。

- `set_world` 的 `world` 可只传需要改动的 `hour`、`weather`、`seed`、`crowd` 或 `terrain`（地面边长 `size`、山地强度 `relief`）。显式传 `items` 会替换全部地面物件和路线，仅在明确要移除 `world` 时传 `world:null`，它不会移除 `objects` 中的道具。
- `add_world_item` 的 `data` 提供 `kind`、`points`，可指定 `group` 和 `visible`。单体用一个点，`yaw` 以度为单位，从 +Z 向 +X 为正，`scale` 等比缩放。线型用世界坐标折线，宽度用 `width`。群演路线用 `route` 和人数 `count`，至少两点，避开建筑物。除路线外可设置 `color`。可将房屋、方块、地形、河道等自由组合，不限于样例。
- `layout_row` 用单体 `kind` 沿 `points` 折线按 `spacing` 间隔创建独立物件。`yaw` 在切线方向上附加旋转，`offset` 为右侧偏移，建议用 `group` 便于后续整体调整。单个物件身份看 `command_results[].id`，沿线排布看 `ids`。
- `edit_world_item` 传 `id` 和局部 `data`，可改点位或外观，保留身份与类型。`move_world_group` 传 `group` 和 `offset:[dx,dz]`。`edit_world_group` 传 `group` 和 `data`，可改组名或显隐。`remove_world_item` 按 `id` 移除单件，`remove_world_group` 按 `group` 移除整组。

例如沿转弯道路一侧布置树木，两条命令按顺序放入同一批。

```json
[{"op":"add_world_item","data":{"kind":"road","points":[[8,12],[20,12],[27,19]],"width":6}},{"op":"layout_row","kind":"tree","points":[[8,12],[20,12],[27,19]],"spacing":4,"offset":4,"group":"行道树"}]
```

## 按剧情预演

先读取文档。把剧情按发生顺序拆成动作与对白节拍，用 `Run stagings apply` 的 `commands` 提交。完整字段见 `schema.command_inputs`。

- 首次调度可先搭景再用 `stage_script`。它沿用已有 `world`，要求只有一个机位，没有轨道、运动路径、运镜或切镜，`objects` 为空或仅含 `set_dressing:true` 的布景道具。已有演员或其他道具时按需局部编排。演员未指定位置时，带模板道具的双人戏先检查中心演区和镜头视线，再沿道路、铺装或通行路线寻找空地。其他调度优先沿路选位，落在可通行的桥上时按桥面定高。显式填写的站位保留原坐标。
- `cast` 逐人填写唯一的 `name` 和 `geometry_key`，可带实际 `catalog_id` 与站位 `position`。每个 `beats` 条目用 `actor` 填角色名，填写 `line` 或 `action`，两者可同时提供。`to` 是对话对象的名字。需要控制节奏时给出 `seconds`，否则按台词长度和移动距离估时。自动分镜包括开场全景、对话过肩和长台词反应镜头。切镜的 `caption` 只在序列监看中显示，导出画面不嵌字幕。
- 已有编排时按需修改具体资源。已有演员用 `perform_actor`，提供实例 `target_id`、动作 `action`、`start_frame`、`end_frame`。动作使用姿势目录中的 ID。与手工编排冲突时检查现有轨道，不要清空它们重试。
- 两种命令都仅在 `walk`、`run` 时传三维终点 `destination`。平地沿用起点 Y。只有可通行的桥面会自动升降，过桥时也可填岸面基准高度或按桥面算出的终点高度。连续走位从桥心下桥时，可继续填上岸后的地面高度。台阶、山坡等高差需手动编排三维路径。

例如在原点附近的空地为离别场面安排对白后转身离开，命令条目如下。提交后按返回的实际切点检查双方视线、走位终点与反应镜头。

```json
{"op":"stage_script","cast":[{"name":"甲","geometry_key":"actor.male.v1","position":[-0.95,0,0]},{"name":"乙","geometry_key":"actor.female.v1","position":[0.95,0,0]}],"beats":[{"actor":"甲","to":"乙","line":"那封信我一直留着，等你回来的时候再交给你。"},{"actor":"乙","action":"walk","destination":[0.95,0,6]}]}
```

## 编辑与原子批次

局部修改用 `apply`，整份替换用 `write`。

`apply` 只接收 `staging_id`、局部资源 `edits` 和编辑命令 `commands`；后两者至少提供一种，不接收 `document` 或顶层 `title`。先合并所有 `edits`，再按顺序执行 `commands`；整个请求成功才保存，失败不留下部分修改。未涉及的内容保持原样，无需重传 `motion_paths`、`camera_moves` 等集合。批次命令字段由 `schema.commands` 查询。

`write` 只接收 `staging_id` 和完整 `document`，不接收 `edits/commands`。先完整读取再替换，保留文档和内部资源 ID，以及所有必填字段；没有运动路径或运镜时，`motion_paths` 和 `camera_moves` 也必须显式写 `[]`。已有内容不能为了补齐字段直接清空。`create` 若显式传入 `document`，同样要求完整；省略则创建空白文档。

- `edits` 是对象数组，每项用 `op` 指定 `create/write/remove`，用 `collection` 指定集合、`id` 定位资源、`data` 提供字段。新资源用 `create`；已有资源用 `write`，它不会创建不存在的资源。创建时可省略 `id`，`results` 按输入顺序返回实际 ID；同批需引用新资源时显式提供唯一 UUID。修改只传需要改动的字段。编辑 tracks 中的单个姿态或属性键时，额外传 `frame` 定位该键。
- `commands` 复用编辑器的行为。`set_key` 按 `target_id/property/frame` 新建或更新键，不必先创建轨道；未提供 `easing` 时保留当前键的缓动。`remove_key` 删除末键时移除轨道。
- 文档级修改也用命令：`set_title` 传 `title`；`set_duration` 传 `duration_frames`，缩短后存在越界动画时拒绝，不自动裁剪；`set_output` 传完整 `output`（width、height、background 及可选 aspect_mode），只替换输出设置。灯光使用已有的 `set_base/set_key`。
- `set_base` 只改没有动画控制的基础属性。有动画时用属性键，不能改一个最终又被动画覆盖的基础值。
- `upsert_path/upsert_move` 的 `data` 使用领域 schema。改变控制区间若会替换已有控制，必须显式传 `replace:true`；先读现有控制再决定。`bake` 将指定路径或运镜转换为键，保留模式与区间外结果，无法满足误差或容量时整次失败。
- `add_camera` 使用机位预设；`set_camera_mode` 在指定帧保留构图，已有方向动画必须先显式处理。`set_cut` 按帧 upsert 切镜，`set_default_camera` 设置首切点前使用的机位。`command_results` 返回实际资源 ID。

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

成功后从 `result.results[0].id` 取得新对象 ID，再用它修改位置：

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

新增机位可用 `add_camera`，从 `command_results` 取得新机位 ID 后再调整构图。

例如在第 24 帧记录位置，在第 48 帧切换机位：

```json
{"command":"stagings","subcommand":"apply","options":{"staging_id":"{staging_id}","commands":[{"op":"set_key","target_id":"{actor_id}","property":"position","frame":24,"value":[2,0,0],"easing":"smoothstep"},{"op":"set_cut","frame":48,"camera_id":"{camera_id}"}]}}
```

`scale` 是 `[x,y,z]` 三轴缩放，每个分量必须在 **0.1 至 10（含边界）**。对象基础值和动画关键帧都受此限制；演员必须三轴等比，道具可以非等比。不要用 0 或 0.01 表示隐藏；隐藏和出现使用 `visible`，对应动画键使用 `hold`。

批次失败表示其中所有改动均未保存。重试前核对错误与当前内容，重新提交该批尚未完成的改动；不能只补一个修正项就认为整批已完成。参数不完整的调用未执行，需要重新提交合法调用。大量动画按独立动作阶段分批，前批成功后再继续；相互依赖的创建、引用和引用修复留在同一批，不反复重写整份大文档。

应用预设使用 `apply_pose`，传 `target_id`、`preset`，无需传模型或完整姿态。程序从目标人物读取 `geometry_key` 并展开对应参数；传 `frame` 时按 `set_key` 新建或更新该帧姿态键，不传时按 `set_base` 修改基础姿态，已有姿态动画时拒绝。命令结果的 `id` 为目标人物实例 ID。

自定义姿态时，从当前采样或 `presets` 的 `catalog=poses`、`ids` 查询取得完整姿态；详情在 `poses[].variants[]` 中，按目标人物的 `geometry_key` 选择，再改需要的角度或高度。每个姿态键保存完整 26 参数。姿势预设仅填姿态，不改世界走位。人物整体走位与朝向使用对象 `position/rotation`；姿态里的身体旋转属于模型内部变换，不代替人物整体转向。

机位朝向分 `free` 和 `look_at`，字段互斥。注视目标使用完整的 point/object/bone 描述，偏移属于目标的局部空间；骨骼目标随本帧姿态求值。需要转向独立动画时用 free 旋转键，需要跟踪人物时用动态引用。切镜决定使用哪台机位，运镜只改变单台机位。

删除对象会移除其专属控制；默认机位、切镜和其他机位的注视引用必须在同批 `edits` 中显式处理。整份替换前必须完整读取，保留文档和内部资源 ID，不用局部列表拼出完整文档。写后回读并核对无关内容和引用。

修改自动保存并同步打开的导演台。同轮对话保留修改前历史快照；`restore` 使用实际快照版本替换整份文档。用户与 Agent 同时编辑同一字段时以后写入为准。

## 预设目录

### 人物模型

新建人物时显式填写 `geometry_key`。已有实例沿用其保存值，应用姿势不重新选择模型。人物库添加会按资料性别选择；资料未指定时当前使用男性人偶作为默认外形，不据此推断人物性别。

| 模型 | geometry_key |
|---|---|
| 男性人偶 | `actor.male.v1` |
| 女性人偶 | `actor.female.v1` |

### 姿势

以下 ID 用于 `apply_pose.preset` 或姿势详情查询，男女模型共用同一套 ID。走路、跑步等名称表示动作中的静态姿态。

| 分类 | ID |
|---|---|
| 站立与展开 | `neutral`、`t_pose` |
| 坐、蹲与跪 | `sit`、`squat`、`kneel`、`kneel_both` |
| 行进姿态 | `walk`、`run` |
| 身体姿态 | `hands_hips`、`lean`、`bow`、`think`、`arms_crossed`、`phone` |
| 动作姿态 | `fight`、`kick`、`throw`、`push` |
| 手势 | `wave`、`point`、`raise_hand`、`cheer` |

### 道具

选型先用 `Run stagings presets` 查询统一素材目录。按中英文名称、ID 或关键词搜索，空格分隔的词需要同时命中。首次查询可省略 `group`，从返回的 `groups` 选择分类。下例查询古建中的客栈。

```json
{"command":"stagings","subcommand":"presets","options":{"catalog":"assets","group":"heritage","query":"客栈"}}
```

`assets` 返回当前页，`total` 为匹配数。`limit` 默认 20，范围 1–50。存在 `next_offset` 时可将其作为下次 `offset`。查详情时只传 `catalog=assets` 和 `ids`，按实际命中顺序选取 1–50 个 ID。

- 返回 `geometry_key` 的素材用 `edits` 在 `objects` 创建 `kind=prop`。本机导入模型位于 `group=local`，创建时还必须原样传 `local_size_m`，不要传文件路径。内置模型和演员不带此字段。
- `group=world` 返回可用的程序化布景类型。把 `kind` 交给 `add_world_item`，按 `placement` 选择单点或折线。单点也可用 `layout_row` 排布。
- 一批 `apply` 可用多条 `edits` 摆放模型，同时用 `commands` 铺路或布置环境。后续移动、缩放或改色用返回的实例 ID；目录 ID 只标识素材。用 `frames` 检查组合后的比例和遮挡。

### 机位

| ID | 含义 |
|---|---|
| `current` | 通用初始机位（通过 add_camera 新建，不复制视口） |
| `front_medium` | 正面中景 |
| `front_close` | 正面近景 |
| `side_close` | 侧面近景 |
| `over_left` | 左侧过肩 |
| `over_right` | 右侧过肩 |
| `high_45` | 高位斜俯视 |
| `low_angle` | 低角度仰视 |
| `bird` | 鸟瞰 |
| `dutch` | 倾斜机位 |

### 运镜

标为“需要主体”的运镜要求机位处于 `look_at` 模式，且 `camera_target` 为 object 或 bone 引用。

| 分类 | 需要主体 | ID |
|---|---|---|
| 基础 | 否 | `static`、`pan_l`、`pan_r`、`tilt_u`、`tilt_d`、`dolly_in`、`dolly_out`、`zoom_in`、`zoom_out`、`truck_l`、`truck_r`、`handheld`、`slide_reveal`、`fly_through`、`whip_pan`、`crash_zoom` |
| 基础 | 是 | `foreground_pass`、`rack_focus` |
| 跟随 | 是 | `follow_pan`、`follow`、`lead`、`side_follow`、`orbit`、`orbit_half`、`orbit_full` |
| 空间 | 否 | `crane_up`、`crane_down`、`rise_out`、`spiral_up`、`spiral_down`、`aerial` |
| 空间 | 是 | `fpv`、`dive` |

## 道具选择与摆放

内置道具详情包含米制尺寸、包围盒、原点、朝向、默认摆放和支撑面高度。通用圆柱与建筑圆柱的基础尺寸不同；餐桌、会议桌、课桌等按用途选取，不凭名称猜尺寸。

模型顶点已按米建好，通常保持 `scale=[1,1,1]`。需要指定外尺寸时，按目标尺寸除以模型基础尺寸计算三轴缩放。平面高度为零，放在 XZ 平面，可从两面观察；缩放不能把它变成有厚度的实体。GLB 已采用 Y 向上坐标，不再补转 90 度。

底面原点的道具在无旋转、`position.y=0` 时落地。武器使用握持点原点，坐标零点以下可能仍有柄或杆；新建的默认位置只负责初始落地，持物时把对象位置移到手掌对应的世界位置，再调整旋转。刀剑和长杆沿 +Y，枪和弓瞄向 +Z，具体方向仍以目录为准。没有自动握持、骨骼挂载、接触解算或物理模拟；人物运动时不会自动带动武器。

坐面、桌面、床面和架面用 `support_heights_m`，不要拿包围盒总高度代替。无旋转时，世界支撑高度为对象位置 Y 加上局部支撑高度乘以 Y 缩放；旋转后需要按对象完整变换计算并检查画面。窗框需按窗台位置抬高，门板与门框分别摆放；灯具、屏幕、轮子、抽屉等只提供静态轮廓，不会自动发光、转动或开合。手机、文件和书默认平放，具体朝向与支撑关系以目录及实际画面为准。

## 采样与画面检查

`sample` 传 `staging_id` 和最多 12 个整数帧，返回对象、完整姿态、各机位、有效机位、灯光和诊断。按关键姿势、运动起止、切镜前后和终点抽样；涉及接触关系时补查对应帧。随机读取不改变播放状态。

`frames` 按关键姿势、接触、运动起止和切镜前后选取最多 16 帧（4×4），返回带帧号和机位标注的拼图。交付前必须用它检查主体是否出画、支撑物是否落地、接触关系是否可见；`sample` 用于核对数值，不能代替看图。

完成编辑与检查后调用一次 `preview` 刷新画布第 0 帧切镜序列图片。保存不会自动刷新画布；生成失败时说明实际状态，不能把已保存说成已更新预览。

## 交付

用户要求把预演导出到画布时，用 `Run stagings export`。从制作画布读取导演台的 `node_id`，或从导演台上下文取得 `staging_id`。同一个调度关联多个节点时，指定 `node_id`。需要锁定当前所读版本时，将 `read` 返回的 `version` 填入 `expected_version`。用返回的 `run_id` 调用 `Run operations wait` 等待终态，成功后用 `result.output.node_id` 或 `result.output.node_path` 引用新节点。

独立文档用 `remove` 删除；仍被制作节点引用时需先处理引用。
