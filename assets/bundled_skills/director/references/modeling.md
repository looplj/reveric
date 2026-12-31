# 三维建模

使用 `Run stagings` 的建模命令生成可复用的静态 GLB，适合布景、建筑、道具、载具、武器、配饰或静帧主体。移动、缩放或改色只编辑目标实例；寻找现成道具可查 `presets` 的 `catalog=assets`；定制造型或修改几何结构才生成模型。需要连续肢体表演的角色使用内置骨骼演员，定制武器、护具或配饰可作为道具挂载到骨骼；静态模型无法驱动关节，不要默认把可动角色拆成大量静态姿态靠显隐硬切替代，确需换模预演时先向用户说明边界。

## 创建与修订

| subcommand | options 与结果 |
|---|---|
| `model-spec` | 可选 `topic`，默认 `core`。查询内置建模脚本语法，材质用 `materials`，高级几何用 `sculta`。已知函数名时直接查询，如 `gear`、`drop` 或 `camera`，不带括号 |
| `model-list` | 分页查看当前作品每件模型的最新版摘要 `entries`（含 `model_id`、`name`、`revision`、`geometry_key`、`local_size_m`）。可选 `offset`（默认 0）、`limit`（默认 20，范围 1–50）。按 `next_offset` 继续翻页 |
| `model-read` | 必填 `model_id`，可选 `revision`，省略时读最新版。用返回的 `source` 修改脚本 |
| `model-build` | 必填 `name`（1–40 字符）、完整 `source`。视觉模型直接调用 `Run` 默认返回预览图，纯文本模型默认不生成预览。Codemode 批量调用默认只返回模型信息和诊断；传 `preview=true` 可取得 `file_path`，需要看图时在脚本外调用 `Run images view`。修订已有模型时同时传 `model_id` 和当前的 `expected_revision` |

非基础几何体先用 `model-spec` 按需核对函数签名。优先用 `loft`、`sweep`、`revolve`、`tube`、`sheet`、`deform`、`smooth` 等塑造曲面与分层主轮廓，不要只用方块堆砌再叠加零碎零件凑面数。源码上限 256 KiB，只写自包含的静态几何、材质与模型内置灯光；即使通用规范提及，也禁用文件读取、外部纹理、环境、相机、渲染、骨骼或动画指令，且自定义名称也不能使用 `load`、`import`、`texture`、`hdri` 或 `*_tex` 后缀。GLB 仅保留标准 PBR 参数（底色、金属度、粗糙度、自发光、透明/清漆）、`unwrap()` 展开的 UV 与模型内置灯光；程序化 `shader=`、`wear=`、`dirt=`、`aniso=`、`fur()` 仅影响构建预览，不会烘焙进 GLB。需要表面贴图或法线细节时，在脚本中用 `unwrap()` 生成 UV，再为对应道具实例配置贴图。预览由宿主安排；本机最多同时运行 2 个构建任务，超出返回 `error_code="resource_exhausted"`（`model_error="busy"`，与 `model_error="timeout"` 区分），批量构建应串行或限流。引擎不可用时说明实际限制。

自然散落或堆叠的静态道具可用 `drop("brick")`。从地面上方放置刚体再调用 drop，检查 `diagnostics.parts` 的包围盒及预览，确认落点。建模只保留落稳后的单件 GLB，布景中无法单独移动其内部零件。要看到下落过程，用独立场景渲染。

随道具移动的灯光可直接写在模型中，例如 `light("point",at=(0,0,0.4),color="#FFD699",power=10)`。聚光灯使用 `light("spot",at=(0,0,0.4),dir=(0,0,-1),angle=60,blend=0.25,power=10)`，角度是完整锥角。灯放在不透明几何体外。脚本里的面光源导出为聚光灯，方向光影响整个场景。布景灯光用导演台的 `set_lights` 单独管理。

道具属性中的「模型内置灯光」可逐灯调色、调强度或重置。批量编辑用 `model_lights`，填写当前 `geometry_key` 和完整 `overrides` 列表。按模型节点深度优先顺序从 0 编号，每项如 `{"index":0,"color":"#FFD699","intensity":2}`。点光和聚光的强度为距光源 1 米处的值。强度 0 关灯，空列表恢复全部原值。换模型时先清空旧灯光覆盖。

建模脚本以米为单位，Z 向上；导出到导演台时坐标映射为脚本 `(x, y, z)` → 导演台 `(x, z, -y)`（脚本的 `-Y` 对应导演台 `+Z` 正面），并按全部导出部件的联合包围盒将底面中心对齐到原点。底部默认贴 `z=0`；不对称外探部件或低于 `z=0` 的几何会拉偏整件中心与落点，做同系列变体或替换已有实例时须保持基准一致。一次构建把所有导出部件放在同一件道具里，临时部件名以 `_` 开头。固定装饰可共用脚本，需单独移动的部件分别构建，先统一配合尺寸。避免把房间与家具合成一件道具，自动走位会按整件的包围盒避障。

多材质道具按材质分成多个公开命名的部件，分别应用 `mat`，一次构建会保留在同一 GLB 中。只对同材质的部件使用 `add` 或 `join`，混合材质合并时可能只保留第一种材质。检查 `diagnostics.parts` 里各部件的材质，不能仅凭无警告判断。

例如制作直径 0.5 米、中心孔直径 0.08 米的黄铜底座，让切削圆柱贯穿底座两端。

```json
{"command":"stagings","subcommand":"model-build","options":{"name":"黄铜底座","source":"base = cyl(0.25, 0.08) | cut(cyl(0.04, 0.12)) | mat(\"brass\")"}}
```

查看 `diagnostics.parts`、`diagnostics.warnings`，核对实际尺寸和预览图。上例应能看到贯通的孔。三角面数或零件数多不等于造型精致，几何检查通过也要检查轮廓与比例。`model-build` 预览是单角度小图，复杂主体或近景道具不要只凭一张小图验收，也不要在 Codemode 里盲写整批模型一次不看图：同系列模型先只建一件样机，放进导演台用多机位 `frames`（正/侧/背/近景）或高清静帧 `render` 验收轮廓、接缝与质感，过关后再派生其余变体。程序化建模擅长硬表面与参数化几何，不等同于专业雕刻与烘焙影视资产，交付时如实说明视觉边界。构建失败按诊断修正，构建成功后继续修改同一件模型要沿用返回的 `model_id`，将最新 `revision` 传给 `expected_revision`。版本冲突先重读最新版，保留用户的修改。

## 放入导演台

源码和修订记录按作品保存在本机，GLB 存入本机道具库。生成模型不会自动摆放，也不会替换已有实例。仅在用户要求入场或替换时编辑导演文档。

用 `Run stagings apply` 的 `edits` 在 `objects` 创建 `kind=prop`，原样填写构建结果中的 `geometry_key` 与全精度 `local_size_m`（不要四舍五入，否则会触发尺寸不匹配错误）。保留原材质时颜色用 `#FFFFFF`。导入后已为 Y 向上、底面居中，无需再转轴。更换模型时只更新指定实例的几何引用和尺寸，保留实例 ID 与既有调度（有旧 `model_lights` 覆盖时同步清空）。用 `frames` 检查场内比例、落点与遮挡。

## 独立场景渲染

桌面本机制作独立三维镜头、程序化材质特写或刚体动画时，用 `Run stagings scene-render` 直接渲染自包含的 Bob 脚本。可写相机、世界、灯光、材质、`drop()`、按 `t`（秒）或 `frame` 驱动的动画。只输出媒体资产和画布节点，不创建导演文档或模型版本。已有导演台工程用 `render` 保留原有调度。

- 必填 `name`（1–60 字符）和 `source`（最多 256 KiB）。剧本作品传 `episode_id`，已有当前集时可省略；画布作品省略。禁止读外部文件，保留建模命令的文件访问限制。脚本中不可使用标识符 `threads`、`fast`、`transparent`。
- `width`、`height` 默认 1280、720，各 64–4096。输出帧数 `frames` 默认 1（PNG），2–900 帧生成无声 MP4，视频宽高必须为偶数。帧率 `fps` 默认 24，范围 1–60。`width × height × frames` 最多 640000000，长镜头按需缩小尺寸或分镜制作。
- `samples` 默认 10，范围 1–64。上述规格以 options 为准。草稿可设 `fast=true`，会省略景深模糊、运动模糊和雨雪。仅静帧支持 `transparent=true`，此时脚本须省略 `fog`，防止雾色填满透明背景。两个开关默认关闭。

例如在画布作品中渲染一秒的落球动画，检查球是否从上方进入接触和反弹阶段。

```json
{"command":"stagings","subcommand":"scene-render","options":{"name":"落球","width":640,"height":360,"frames":24,"fps":24,"fast":true,"source":"ball = sphere(0.14) | move(0,0,1) | mat(\"brass\")\ndrop(\"ball\",bounce=0.6)\ncamera((0,-3,0.7),(0,0,0.55),fov=32)"}}
```

等 `run_id` 对应的后台任务完成再取 `result.output.asset_id`。渲染与导演台离线输出共用一个任务位。检查 `result.diagnostics` 和实际画面，再把资产 ID 填入 Compose 的 `config.sources`，用 `drawImage` 或 `drawVideo` 叠加文字、光效与音频。修改包装时复用原资产。
