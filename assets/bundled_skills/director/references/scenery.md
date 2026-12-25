# 布景与道具

## 布景和环境

只查场景名称、说明或推荐选景时，直接用 `Run stagings presets` 指定 `catalog=locations`，无需创建或读取工程。用中文片场名、地点词、说明中的动作或戏份搜索，空格表示同时满足，`|` 分隔候选分支。例如查客栈里适合拍对话的场景。

```json
{"command":"stagings","subcommand":"presets","options":{"catalog":"locations","query":"听风客栈 文戏","limit":3}}
```

读取 `locations` 当前页的中文名 `name`、场景说明 `description`、分组 `group/group_name` 和戏份 `types`（打戏 `action`、文戏 `dialogue`、感情戏 `romance`）。按需从 `groups` 取分组 ID 传给 `group`。默认返回 8 条，`limit` 范围 1–50。需要更多候选时用 `next_offset` 作为下一次的 `offset`。已知 ID 时只传 `catalog=locations` 和 `ids`（1–50 个），可查是否沿用时刻和天气 `preserves_environment`。只想加单件模型时查 `catalog=assets`。

搭景前用 `read-object` 读 `world`，用 `read-collection` 分页检查 `objects`。仅当 `world.items` 为空（含尚无 `world`）且没有 `set_dressing:true` 的道具时，才可在 `Run stagings apply` 的 `commands` 中使用 `load_location`。把选中条目的 `id` 传给 `preset`，例如上例命中前堂后用 `{"op":"load_location","preset":"inn_hall"}`。载入会展开地面物件和路线，添加可编辑的模板道具，保留其他道具。需要自定天气或时刻时，在载入后执行 `set_world`。已有布景按实际 ID 局部调整，地面物件用下列命令，道具用 `edits` 编辑 `objects`。禁止先清空布景绕过限制。

坐标为米，`world.items` 用地面 `[x,z]`，道具、演员和机位用 `[x,y,z]`。场景结构见 `schema.document.properties.world`，几何预算和分类见 `schema.world_layout`。

- `set_world` 的 `world` 可只传需要改动的 `hour`、`weather`、`seed`、`crowd` 或 `terrain`（地面边长 `size`、山地强度 `relief`）。尚无环境时，传入对象会按界面新建空白场地的默认值补齐未指定的设置，包括自然地形、天空、自然采光、自动雾、15:00 和晴天。显式传 `items` 会替换全部地面物件和路线，仅在明确要移除 `world` 时传 `world:null`，它不会移除 `objects` 中的道具。
- 地面、背景、采光和雾可分别设置。已有自搭地板或悬空场景可用 `{"op":"set_world","world":{"ground":"none","background":"solid","sunlight":false,"fog":"none","weather":"clear"}}`。地面也可用 `solid`（`ground_color` 和 `terrain.size`）或 `terrain`。纯色背景取 `output.background`，渐变用 `gradient` 和 `gradient_top/gradient_bottom`，自然天空用 `sky`。图片用 `image` 和本机导入的 `background_image` 摘要，不能填路径或凭空生成摘要。换设备需重新选择原图。
- `sunlight:false` 使手动灯光独立于时刻和天气。雾可选 `auto` 或 `custom`（`fog_color` 和 `fog_density`）。主光颜色 `lighting.key_color`、方向与强度、环境强度用文档内部 ID 作 `target_id`。道具 `emissive_strength` 使用道具颜色，只改变自身亮度。照亮周边可添加场景局部灯，或使用随道具移动的[模型内置灯光](modeling.md)。
- `set_lights` 整组替换 `lights`，改前保留仍需使用的灯。最多 16 盏，空数组清空。可同传 `key_shadows` 控制主光阴影。点光示例 `{"kind":"point","position":[0,3,1],"color":"#FF8040","intensity":20,"range":8}`，射程 0 表示无限。聚光改用 `kind:"spot"` 并提供 `direction` 和半锥角 `angle`（1–89 度）。
- `add_world_item` 的 `data` 提供 `kind`、`points`，可指定 `group` 和 `visible`。单体用一个点，`yaw` 以度为单位，从 +Z 向 +X 为正，`scale` 等比缩放。线型用世界坐标折线，宽度用 `width`。群演路线用 `route` 和人数 `count`，至少两点，避开建筑物。除路线外可设置 `color`。可将房屋、方块、地形、河道等自由组合，不限于样例。
- `layout_row` 用单体 `kind` 沿 `points` 折线按 `spacing` 间隔创建独立物件。`yaw` 在切线方向上附加旋转，`offset` 为右侧偏移，建议用 `group` 便于后续整体调整。单个物件身份看 `command_results[].id`，沿线排布看 `ids`。
- `edit_world_item` 传 `id` 和局部 `data`，可改点位或外观，保留身份与类型。`move_world_group` 传 `group` 和 `offset:[dx,dz]`。`edit_world_group` 传 `group` 和 `data`，可改组名或显隐。`remove_world_item` 按 `id` 移除单件，`remove_world_group` 按 `group` 移除整组。

例如沿转弯道路一侧布置树木，两条命令按顺序放入同一批。

```json
[{"op":"add_world_item","data":{"kind":"road","points":[[8,12],[20,12],[27,19]],"width":6}},{"op":"layout_row","kind":"tree","points":[[8,12],[20,12],[27,19]],"spacing":4,"offset":4,"group":"行道树"}]
```

### 道具

选型先用 `Run stagings presets` 查询统一素材目录。场内占位优先复用现有素材；造型或尺寸有特殊要求时可单独建模。按中英文名称、ID 或关键词搜索，空格表示同时满足，`|` 表示或。例如 `剑|盾|工业 栈桥`。各分支轮流取结果，去重后分页。分支无直接结果时，至少三个汉字或五个英文字母的词可容一次增删替换，选用前核对名称与尺寸。首次查询可省略 `group`，从返回的 `groups` 选择分类。下例查询古建中的客栈。

```json
{"command":"stagings","subcommand":"presets","options":{"catalog":"assets","group":"heritage","query":"客栈"}}
```

`assets` 返回当前页，`total` 为匹配数。`limit` 默认 20，范围 1–50。存在 `next_offset` 时可将其作为下次 `offset`。查详情时只传 `catalog=assets` 和 `ids`，按实际命中顺序选取 1–50 个 ID。

- 返回 `geometry_key` 的素材用 `edits` 在 `objects` 创建 `kind=prop`。本机导入模型位于 `group=local`，创建时还必须原样传 `local_size_m`，不要传文件路径。内置模型和演员不带此字段。
- `group=world` 返回可用的程序化布景类型。把 `kind` 交给 `add_world_item`，按 `placement` 选择单点或折线。单点也可用 `layout_row` 排布。
- 一批 `apply` 可用多条 `edits` 摆放模型，同时用 `commands` 铺路或布置环境。后续移动、缩放或改色用返回的实例 ID；目录 ID 只标识素材。用 `frames` 检查组合后的比例和遮挡。

## 道具选择与摆放

内置道具详情包含米制尺寸、包围盒、原点、朝向、默认摆放和支撑面高度。通用圆柱与建筑圆柱的基础尺寸不同；餐桌、会议桌、课桌等按用途选取，不凭名称猜尺寸。

模型顶点已按米建好，通常保持 `scale=[1,1,1]`。需要指定外尺寸时，按目标尺寸除以模型基础尺寸计算三轴缩放。平面高度为零，放在 XZ 平面，可从两面观察；缩放不能把它变成有厚度的实体。GLB 已采用 Y 向上坐标，不再补转 90 度。

底面原点的道具在无旋转、`position.y=0` 时落地。武器使用握持点原点，坐标零点以下可能仍有柄或杆；刀剑和长杆沿 +Y，枪和弓瞄向 +Z，具体方向以目录为准。

需要组合外形时，用 `catalog=assets`、`group=basic` 按轮廓选三角柱、梯形板、楔形体、扇形或斜切长方体等。`prop.wings.v1` 是一整副素色双翼，只创建一个实例，选 `back` 挂在背部。仅在两侧需要独立动作或不同外形时，才用两个单翼道具分别选 `left_wing` 和 `right_wing`，单翼根部在底边，沿局部 +Y 展开。检查动作幅度最大时手、脸和关键道具是否可见。装饰件遮挡动作时先调尺寸和角度，仍无法辨认就省略非必要装饰。

坐面、桌面、床面和架面用 `support_heights_m`，不要拿包围盒总高度代替。无旋转时，世界支撑高度为对象位置 Y 加上局部支撑高度乘以 Y 缩放；旋转后需要按对象完整变换计算并检查画面。窗框需按窗台位置抬高，门板与门框分别摆放；内置素材库的灯具、屏幕、轮子、抽屉等只提供静态轮廓，不会自动发光、转动或开合。手机、文件和书默认平放，具体朝向与支撑关系以目录及实际画面为准。

## 道具材质和旋转中心

以下设置只影响选中的道具实例。用 `read-object` 核对当前值，再用 `Run stagings apply` 的 `edits` 写入。它们是静态字段，旋转动画仍用 `rotation` 关键帧。

- `pivot_m` 是相对原始模型原点的局部三维偏移，使用未缩放的米制坐标。默认 `[0,0,0]`。底面居中的门板宽 1 米时，`[-0.5,0,0]` 让它绕左侧门轴转动。底面居中的齿轮要绕几何中心转动，可取 `[0,高度/2,0]`。先设轴心再旋转，已旋转的物件换轴心会改变外观位置。挂载时该点对齐骨骼挂点。机位跟踪这个点时，目标的局部 `offset` 填同一向量。
- `material` 是整组替换，且作用于该道具实例的全部子网格。先合并要保留的字段；传 `{}` 可移除全部材质覆盖。可选 `metallic` 和 `roughness` 在 0–1 之间，留空沿用原值。提高粗糙度会使反光更分散；高金属度模型在暗场缺少反射环境时易发黑，应配合主光与补光核对亮度。需保留模型原配色时用白色且不额外发光。
- 使用当前作品或共享库中的静态图片作贴图时，先调用 `Run stagings import-texture`，options 只传 `asset_id`。把返回的 `digest` 填入 `material.base_color_map`（底色）或 `material.normal_map`（切线空间法线）。不要传路径。贴图仅存本机，每个工程按用途和摘要去重后最多 8 张。注意 `base_color_map` 会覆盖整件道具全部子网格的底色并置白底色因子，多材质模型若需不同部件使用不同贴图，应拆成独立道具实例；模型缺少 UV 时会使用盒式投影，文字和图案需要检查方向（程序化建模可用 `unwrap()` 导出 UV）。

例如给已有门板指定铰链并调整反光，在 `edits` 中使用如下条目，替换实际实例 ID。

```json
{"op":"write","collection":"objects","id":"{object_id}","data":{"pivot_m":[-0.5,0,0],"material":{"metallic":0.75,"roughness":0.35}}}
```
