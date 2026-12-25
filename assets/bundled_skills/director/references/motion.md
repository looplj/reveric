# 人物与镜头调度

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

## 动作与切镜

- `upsert_path/upsert_move` 的 `data` 使用领域 schema。改变控制区间若会替换已有控制，必须显式传 `replace:true`；先读现有控制再决定。`bake` 将指定路径或运镜转换为键，保留模式与区间外结果，无法满足误差或容量时整次失败。
- `add_camera` 使用机位预设；`set_camera_mode` 在指定帧保留构图，已有方向动画必须先显式处理。`set_cut` 传 `frame` 和 `camera_id`，按帧新增或更新切镜。可带 `caption`（1–1100 字符，首尾无空白），省略时保留原字幕。`set_default_camera` 设置首切点前使用的机位。`command_results` 每项含 `op` 和 `id`，无对应资源时 ID 可为 null，批量布置可附带 `ids`。

新增机位可用 `add_camera`，从 `command_results` 取得新机位 ID 后再调整构图。

例如在第 24 帧记录位置，在第 48 帧切换机位：

```json
{"command":"stagings","subcommand":"apply","options":{"staging_id":"{staging_id}","commands":[{"op":"set_key","target_id":"{actor_id}","property":"position","frame":24,"value":[2,0,0],"easing":"smoothstep"},{"op":"set_cut","frame":48,"camera_id":"{camera_id}","caption":"切至对方的反应"}]}}
```

应用预设使用 `apply_pose`，传 `target_id`、`preset`，无需传模型或完整姿态。程序从目标人物读取 `geometry_key` 并展开对应参数；传 `frame` 时按 `set_key` 新建或更新该帧姿态键，不传时按 `set_base` 修改基础姿态，已有姿态动画时拒绝。命令结果的 `id` 为目标人物实例 ID。

自定义姿态时，从当前采样或 `presets` 的 `catalog=poses`、`ids` 查询取得完整姿态；详情在 `poses[].variants[]` 中，按目标人物的 `geometry_key` 选择，再改需要的角度或高度。每个姿态键保存完整 26 参数。姿势预设仅填姿态，不改世界走位。人物整体走位与朝向使用对象 `position/rotation`；姿态里的身体旋转属于模型内部变换，不代替人物整体转向。

机位朝向分 `free` 和 `look_at`，字段互斥。注视目标使用完整的 point/object/bone 描述，偏移属于目标的局部空间并随对象 `scale` 缩放（不要直接按缩放后的世界米填写）；骨骼目标随本帧姿态求值。需要转向独立动画时用 free 旋转键，需要跟踪人物时用动态引用。切镜决定使用哪台机位，运镜只改变单台机位。

## 持物与穿戴

持物和穿戴优先在 `commands` 使用挂载预设，例如 `{"op":"attach_prop","prop_id":"{prop_id}","actor_id":"{actor_id}","preset":"right_hand"}`。用 `Run stagings presets` 传 `catalog=attachments` 查预设 ID 和骨骼，带 `ids` 查看定位说明。左右以演员自身为准。先设好人物和道具的基础缩放，再选手、前臂、肩、腰、背、头顶或翼根。预设按当前基础尺寸展开成可编辑的骨骼、偏移与旋转，之后改变尺寸要重新核对位置。

`preset` 与 `bone` 二选一。需要自定挂点时从 `schema` 选骨骼，如 `bone:"rightHand"`。骨骼局部 `offset` 以米计并随演员缩放，`rotation` 为 xyzw 四元数。传入时分别覆盖对应预设值，直接指定骨骼时默认零偏移和单位旋转。道具跟随骨骼，缩放和显隐独立，不用逐帧搬动。

`start_frame` 默认 0，`end_frame` 不含该帧，省略则持续挂载。同一起帧替换，其余时段不可重叠。用 `detach_prop` 传 `prop_id` 和 `frame` 松手，起帧松手会取消该段。松手时保留世界变换并过渡到后续手工键，松手帧已有手工键时以键为准。删除演员前须处理关联挂载。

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
