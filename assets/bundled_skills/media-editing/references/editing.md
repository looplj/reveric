# 剪辑工程

用于可继续编辑的时间线、音轨与字幕；人物和机位的预演时间轴由 `Run stagings` 编辑。操作参数与 commands 契约见下文。

editing 负责组织素材并剪辑成片，FFmpeg 负责素材加工。需要先转码、降噪或处理外部字幕时，读取媒体加工附件，取得处理后的文件，再通过 add_media 或 replace_source 显式使用。工程内的顺序、片段区间、音量、字幕与叠加效果保留为可编辑数据，不提前压成单个文件来代替时间线修改。

界面“剪辑／多轨剪辑”中的片段属于时间线；其“分割”操作切开时间线片段，不调用“AI 拆分镜”，也不创建新的场内分镜。主轨、叠加、字幕、文字、对白、音效和音乐按读取到的轨道角色定位。

## 命令参数

调用格式为 `{"command":"editing","subcommand":"操作名","options":{...}}`，需要当前作品会话。

| subcommand | 必填 options | 可选 options 与行为 |
|---|---|---|
| `list` | 无 | `offset=0`、`limit=50`，limit 为 1..200 |
| `create` | `title`、`ratio`；剧本作品还需 `episode_id` | ratio 为 21:9、16:9、4:3、1:1、3:4 或 9:16。可选 `fps` 为 24（默认）、30、48、60 |
| `duplicate` | `editing_id` | 可选 `title`、`expected_revision`；克隆整份时间线，在原剪辑所在画布创建新节点 |
| `read` | `editing_id` | `track_id` 或 `start_frame` + `end_frame`，两种过滤互斥 |
| `apply` | `editing_id`、`expected_revision`、`commands` | commands 为 1..100 条且不超过 256 KiB |
| `undo` / `redo` | `editing_id`、`expected_revision` | 与当前应用界面共用撤销历史 |
| `analyze_beats` | `editing_id`、`expected_revision`、`start_frame`、`end_frame` | 分析左闭右开区间内混音的起音，最长 60 秒。可传 `solo_clip_id` 只分析一个发声片段 |
| `inspect_audio` | `editing_id`、`expected_revision`、`start_frame`、`end_frame` | 检查左闭右开区间（最多 10 秒），返回逐帧混音、各发声片段的峰值与 RMS（dBFS）、低电平区间。传 `clip_id` 只列出该片段的统计，混音统计仍包含全部发声片段。 |
| `visualize_audio` | `editing_id`、`expected_revision`、`start_frame`、`end_frame` | 查看混音的波形、声谱图、RMS 电平曲线和片段边界。可传 `solo_clip_id` 单看一个发声片段。 |
| `listen_audio` | `editing_id`、`expected_revision`、`start_frame`、`end_frame` | 试听处理后的混音。可传 `solo_clip_id` 单听一个发声片段。 |
| `frames` | `editing_id`、`expected_revision`、`frames` | 返回合成时间线的画面拼图 |
| `preview` | `editing_id`、`expected_revision` | 返回 480p MP4 |
| `export` | `editing_id`、`expected_revision` | 可选 `resolution`、`video_codec`（默认 `h264`，也可选 `hevc`）。在剪辑所在的制作画布生成关联视频节点 |
| `analyze_mix` / `auto_mix` | `editing_id`、`expected_revision` | 可选 `target_lufs`（−30..−10，默认 −16）、`duck_db`（0..24，默认 10）。前者只分析，后者应用 |
| `clear_auto_mix` | `editing_id`、`expected_revision` | 清除自动混音，保留手动音量和关键帧 |
| `add_timeline` | `editing_id`、`expected_revision`、`child_id` | 同一作品内插入主轨，`index` 默认末尾，`follow` 默认 true |
| `apply_subject_effect` | `editing_id`、`expected_revision`、`clip_id`、`effect` | 使用追踪得到的 `track_id`，清除时省略 |
| `export_project` | `editing_id`、`expected_revision`、`format` | jianying、capcut、xml、fcpxml 或 otio，可选 `resolution`，始终带素材 |
| `cleanup` | `run_id` | 清理已结束预览任务的会话输出，重复执行安全 |

## 定位与读取

`visualize_audio` 和 `listen_audio` 在 Codemode 外调用，区间左闭右开，最长 60 秒。用 `visualize_audio` 查看节奏和切点，用 `inspect_audio` 测量切点两侧的电平。判断台词、声源或异常是否消失需要用 `listen_audio` 试听实际混音；只拿到数值或图时说明依据和限制。排查配乐遮挡对白时可单听相关片段，再与同一段混音比较。改动后使用新 revision 对同一区间复查。

先读取当前制作画布的剪辑节点。剧本作品用 `Read /episodes/{episode_id}/production/canvas/nodes`，画布作品用 `Read /production/canvas/nodes`。用节点的 `ref_id` 读取工程及其 revision、轨道与片段 ID。已有工程局部调整直接修改选中的时间线。

`Run editing create` 会同时创建剪辑节点；剧本作品传真实 `episode_id`，画布作品省略。节点的 `ref_id` 就是 `editing_id`。`create` 和 `duplicate` 都返回新工程的 `editing_id`、`revision`、`node_id` 和 `node_path`，用 `read` 获取时间线。`create` 还返回初始轨道的 `track_ids`，复制工程则沿用原轨道和片段的 ID。同一画布有多个版本时，先确认要修改的节点；`Run editing list` 可查看整个作品中的工程。

```json
{"command":"editing","subcommand":"read","options":{"editing_id":"{editing_id}"}}
```

read 可选 track_id，或同时给 start_frame / end_frame 查询全局帧区间，两种过滤不能混用。时间轴按返回的 fps 换算帧数，不能把秒直接填入 frame 字段。读取结果统一使用 snake_case。片段层包含 `id/track_id/name/start_frame/duration_frames/origin/content`，按 `content.kind` 区分 video、audio、text。普通 video/audio 的素材位于 `content.source`，字段为 `asset_id/media_type/duration_us/has_audio`，素材入点为 `content.source_in_us`，倍速为 `content.speed`（缺省为 1）；video 与 text 的变换和透明度位于 `content.transform` 和 `content.opacity`，text 另有 `text/style/appearance`。Compose 片段为 video，`content.source` 包含 `media_type:"compose"`、`compose_id`、`duration_us`、`has_audio`，实际版本和参数在 `content.compose` 中。片段的 `keyframes/blend_mode/color_grade/effects` 与 content 同级。工程顶层可有 `transitions/effects/color_grade/markers`，筛选片段时仍返回这些全局字段。命令参数仍以下方 commands 表为准，比如 `text_style` 修改 `content.style`。

`origin` 可空；`type=production_clip` 时 id 记录制作片段来源，实际素材以 `content.source.asset_id` 为准，不随制作片段后来更换采用结果而变化。使用 production_clip_id 加入或替换时写入 origin，使用 path 替换时清空；分割沿用来源记录。

## 原子修改

每条 command 都包含 `op`，其余参数如下；未知字段使整组失败。表中未标可选的参数必须提供。

| op | 参数 |
|---|---|
| `add_video_track` | 可选 `id`，新建视频叠加轨 |
| `add_audio_track` | 可选 `id`；新建普通音频轨 |
| `add_text_track` | 可选 `id`；新建文字轨 |
| `update_track` | `track_id`、`fields`，fields 可含 name、locked、hidden、muted；muted 仅用于音轨 |
| `reorder_track` | `track_id`、`order` |
| `remove_track` | `track_id` |
| `add_media` | `track_id`、path 或 production_clip_id 二选一；主轨用 `index`，其他轨道用 `start_frame`；可选 `id` |
| `add_compose` | `track_id`、`compose`，主轨用 `index`，叠加轨用 `start_frame`，可选 `id` |
| `replace_with_compose` | `clip_id`、`compose`，原地替换视频轨片段 |
| `add_text` | `track_id`、`start_frame`、`text`；可选 `id`；默认 3 秒，遇下一个片段时缩短 |
| `reorder_clip` | `clip_id`、`index` |
| `move_clip` | `clip_id`、`start_frame`；可选 `track_id`，仅用于非主轨 |
| `trim_clip` | `clip_id`、`start_frame`、`end_frame`，使用当前时间线坐标 |
| `split_clip` | `clip_id`、`frame`，切点严格位于片段内部 |
| `duplicate_clip` | `clip_id`；主轨用 `index`，其他轨道用 `start_frame`；可选新 `id` |
| `remove_clip` | `clip_id` |
| `update_clip` | `clip_id`、`fields`，fields 可含 name、scale、opacity、x、y、anchor_x、anchor_y、gain_db、fade_in_frames、fade_out_frames、speed、text、text_style，视觉属性、脚本引用和关键帧见下文 |
| `apply_motion_preset` | `clip_id`、`preset`，可选值为 push_in、pull_out、pan、beat_bounce、impact_shake，覆盖涉及属性的关键帧 |
| `set_global_grade` | `color_grade`，全局调色 |
| `set_effect` | `start_frame`、`duration_frames`、`compose`，可选 `id`，同 ID 替换原区间特效。返回 `effect_id` |
| `remove_effect` | `id`，移除区间特效 |
| `set_transition` | `track_id`、`from_clip_id`、`to_clip_id`、`type`、`duration_frames`、`time_mode`，可选 `id` 及下文参数。返回 `transition_id` |
| `update_transition` | `id`、`fields`，修改同一接缝的转场参数 |
| `remove_transition` | `id`，移除转场 |
| `set_markers` | `markers` 为对象数组，每项必填 `frame`，可选字符串 `label`、`kind`。整体替换 |
| `clear_markers` | 无参数，清空标记 |
| `set_fps` | `fps` 取值同 create。所有轨道需解锁，按时间折算片段、动画和标记，检查取整后的切点及音画同步 |
| `extract_audio` | `clip_id`；可选 `track_id`，将有原声且未分离的视频片段原声放到音频轨 |
| `replace_source` | `clip_id`、path 或 production_clip_id 二选一 |
| `set_ratio` | `ratio`，取值与 create 相同 |
| `rename` | `title` |

每次修改前读取最新 revision，以 expected_revision 提交。apply 的 commands 一组最多 100 条、256 KiB；整组成功才提交一个 revision 和一个撤销步骤，失败不保留部分时间线修改。成功时从 `command_results` 按命令顺序读取 `op`、`created_clip_ids`、`created_track_ids`，从顶层 `changes` 核对整组执行前后的片段区间。

```json
{"command":"editing","subcommand":"apply","options":{"editing_id":"{editing_id}","expected_revision":0,"commands":[{"op":"rename","title":"开场剪辑"}]}}
```

示例中的 revision 必须换成刚读取的值。普通媒体通过 path 或 production_clip_id 二选一加入；后者必须已有采用资产。导入后的时间线来源保存 `content.source.asset_id`，读取到的 ID 用于识别素材。主轨按 index 排列，其余轨道按 start_frame 定位。trim_clip 使用当前时间线坐标，split_clip 的切点必须在片段内部；不把它们当成原文件时间戳。

新对象可提供唯一 ID 供同批后续命令引用；已有对象只使用读到的 ID。锁定轨道先单独解锁，再提交后续修改。遇到 conflict 重新读取用户最新编辑，重新计算本次变更，不复用旧 revision 强行提交。

`update_clip` 的字段按内容类型生效：视频可改 scale、opacity、位置、gain_db、fades 与 speed，音频可改 gain_db、fades 与 speed，文字可改 text、text_style、scale、opacity 与位置；三类都可改 name。视频与文字 scale 均为 0.2 至 4；opacity 为 0 至 1；gain_db 为 -60 至 12。text_style 为 `subtitle`（默认字号为画面短边的 5%）或 `title`（7.5%），文字 scale 在此基础上缩放。

speed 为 0.25 至 4，图片固定为 1；声音变速不变调。改倍速保留源入点和所用素材区间，时长变为原时长 × 原倍速 ÷ 新倍速，受源素材剩余长度限制；主轨后续片段随之前移或顺延，其他轨道变长时与后一片段重叠则失败。需要按目标时长调速时，先用 speed 调速，再用 trim_clip 修整。

位置由 x、y、anchor_x、anchor_y 共同决定，四者均为 0 至 1：图层框上的锚点 (anchor_x, anchor_y) 落在画面的 (x, y)，坐标按画面宽高归一化，(0,0) 为左上角。无需知道文字宽度即可贴边，例如右上角留 4% 边距用 `{"x":0.96,"y":0.04,"anchor_x":1,"anchor_y":0}`，底部居中用 `{"x":0.5,"y":0.91,"anchor_x":0.5,"anchor_y":1}`（新文字的默认位置）。多行文字按 anchor_x 左、中、右对齐，超过画面宽度 84% 时自动折行。视频图层框为画面的 scale 倍，素材在框内保持比例并居中；素材与工程比例不同时，实际画面边缘不一定贴住框边。

视频只改 scale、不给位置字段且仍在自动位置时，scale 小于 1 摆到右上角（上、右各留 6%），大于或等于 1 时居中；同时给出位置字段或之前已手动定位时保持给定位置。

字幕轨（role `subtitle`）按导出时选择的字幕方式处理，SRT 只收录其中 `subtitle` 样式的片段；文字轨（role `text`）总是烧录进画面，适合水印、标注和角标。同一时刻需要叠放多段文字时，用 add_text_track 新建文字轨分别放置；同类轨道按 order 自下而上叠放。

`extract_audio` 保留原时间位置、时长、源入点、音量、淡入淡出及 origin。省略 track_id 时，优先找整个片段区间空闲且未锁定、未静音、未隐藏的对白轨，其次找普通音频轨，没有则自动新建普通音频轨；不自动使用音效或音乐轨。显式指定轨道时必须为未锁定的音频轨，区间占用则失败，不自动换轨或截短。结果通过 created_clip_ids 和 created_track_ids 返回新对象。

分离后视频的 `content.audio_detached` 为 true，预览和导出不再混入其原声。视频与独立音频之后分别编辑，移动、裁切、删除或重排画面不会自动调整音频。替换为新的有原声视频时继续保持静音，已分离音频仍保留旧素材；替换为图片或无原声视频时该字段为 false。所有 video 内容都保存此布尔值，仅带原声的视频允许为 true。分离及自动建轨可以一次撤销。

undo / redo 同样需要最新 expected_revision，历史与当前运行应用的界面共用；执行前明确要撤销的范围，不能假定只会撤销 Agent 自己的改动。修改后回读轨道、片段、时间范围及引用。

## 画面与节奏

在 `update_clip.fields` 中按需传以下字段。修改列表或嵌套对象时先读取并保留仍需使用的成员，传入值整体替换对应字段。

- 视频或文字可用 `rotation_deg`、布尔值 `flip_x/flip_y`、`blend_mode`（srcOver、screen、multiply、overlay、plus、softLight、hardLight、darken、lighten、difference）。视频的 `crop` 为归一化的 [左,上,右,下]，传 null 清除。
- 片段和全局的 `color_grade` 均接受 brightness、temperature、tint（−1..1），contrast、saturation（0..2），s_curve、sharpen、vignette、grain（0..1）。传 `{}` 清除。
- 文字的 `appearance` 可含 font_family、weight（100..900，步长 100）、color、gradient（至少两个颜色）、stroke_color、stroke_width、shadow（color、dx、dy、blur）、background_color、background_radius、keywords（词数组）、highlight_color。颜色使用十六进制。可叠加 `animation`，其中 type 为 fade、slide、scale 或 typewriter，可选 split（grapheme、word、line）、enter_frames、exit_frames、stagger_frames 和 easing。
- `keyframes` 按属性名组织，视频和文字支持 scale、x、y、rotation_deg、opacity，视频和音频支持 gain_db。每条曲线包含按帧严格递增的点，frame 从片段开头的 0 到 duration_frames − 1，value 取对应属性允许的数值。easing 控制该点到下一点的插值，支持 linear（默认）、smooth、hold、spring、easeInOutExpo、easeOutCubic、pchip 或三次贝塞尔数组 [x1,y1,x2,y2]。首尾外保持端点值。例，片段至少 25 帧时可用 `{"keyframes":{"scale":[{"frame":0,"value":1,"easing":"smooth"},{"frame":24,"value":1.15}]}}` 做推进。
- `analyze_beats` 的 `beats` 含时间线绝对帧 frame、毫秒 time_ms 与强度 strength。起音是候选点，先试听和比较镜头动作，再把选中帧转为 `{"frame":48,"kind":"beat"}` 等标记，保留原有标记。用作片段关键帧时减去片段 start_frame。

## 转场

同一视频轨上前后相接的片段可设置转场。时长至少 2 帧，相邻转场窗口不能相交。明确选择 `time_mode`，根据用户要求保留总时长、允许缩短或使用定格，不擅自改用别的策略。

- `handles` 保留切点，转场前半段用后片入点之前的素材，后半段用前片出点之后的素材。奇数帧多出的一帧归后半段。余量不足时根据返回的 from_tail_frames、to_head_frames 调整。
- `freeze` 同样保留切点，先用真实余量，缺少的画面用边界帧延伸。
- `overlap` 将后片及该轨后续片段前移整个转场时长。移除时恢复，其他轨道不跟随，需复查独立音频与字幕。

可选 `audio_crossfade:true` 对片段原声等功率交叉淡化，没有素材的部分保持静音。关闭时 overlap 在窗口中点切换原声。独立音轨另行调整。

内置 `type` 与 `Run compose spec` 的 `stdlib` 中 `std.transition` 同名。按该预设选择 direction、focus、params、effects。focus 用工程 1080p 逻辑画幅像素坐标，mask 使用路径字符串。easing 支持 linear、smooth、hold、spring、easeInOutExpo 或贝塞尔数组。自定义转场传 `type:"compose"` 和角色为 transition 的 `compose` 引用。

以下示例适合允许边界定格、需要保留切点的情况。换成实际 ID、最新工程 revision 并按 fps 选择时长。检查转场首、中、末帧及两侧原声。

```json
{"command":"editing","subcommand":"apply","options":{"editing_id":"{editing_id}","expected_revision":0,"commands":[{"op":"set_transition","track_id":"V1","from_clip_id":"a","to_clip_id":"b","type":"whipPan","direction":"left","duration_frames":10,"time_mode":"freeze","audio_crossfade":true}]}}
```

## 绑定 Compose 脚本

用当前作品的脚本。每个引用必填 `compose_id` 和 `revision`，正整数固定版本，`"latest"` 跟随新版本。可选 `enabled`、`params`、`keyframes`。先用 `compose read` 核对角色与参数。只有数值参数可用关键帧，帧号从绑定区间开头的 0 算起。脚本的 revision 与剪辑的 expected_revision 分开管理。需要复现验收结果时固定脚本版本，导出后核对 `compose_bindings`。

- 独立画面用 `add_compose` 或 `replace_with_compose`，角色为 clip。可通过 `update_clip.fields.compose` 更新引用。
- 保留原素材并为单个片段加特效，用 `update_clip.fields.effects`，按数组顺序应用角色为 effect 的引用。替换素材时保留这组效果。可用 `enabled:false` 暂停单项，传空数组移除全部。
- 跨镜头处理已合成画面用 `set_effect`，例如下列命令。使用最新工程 revision，把 ID、版本和参数换成真实的 effect 脚本及其声明。用 `editing frames` 比较区间内外的画面，并复查叠加层和字幕。

```json
{"command":"editing","subcommand":"apply","options":{"editing_id":"{editing_id}","expected_revision":0,"commands":[{"op":"set_effect","start_frame":48,"duration_frames":24,"compose":{"compose_id":"{compose_id}","revision":1,"keyframes":{"amount":[{"frame":0,"value":0},{"frame":8,"value":0.6},{"frame":23,"value":0}]}}}]}}
```

## 把生成片段剪成成片

用户要成片时，按顺序把片段加入主轨只是起点。生成片段的头尾常带起势、停顿、重复交代或偏离设定的画面，多段原音直接拼接也常出现明显音量断层或底噪突跳：

- **画面修剪**：先用 `Run videos visualize` 定位变化，再用 `videos frames`（见[媒体检查](media.md)）在原素材的开头、结尾和提示词写明的镜头切点前后取带时间标注的拼图，一次看不清就在变化处加密采样；据此裁掉不承担信息的部分，把切点放在动作完成或镜头转换处。素材时间按 fps 换算成时间线帧号后再 `trim_clip`，修改后用 `editing frames` 在合成时间线上验收，并按下文检查接缝。成片时长由保留的内容决定，不为凑满计划时长留下有问题的画面；与目标时长的差距在交付时说明。
- **声音与响度收平**：拼接多段生成视频后，用 `inspect_audio` 检查各段及切点两侧的峰值、RMS（dBFS）与低电平区间；发现段间明显音量断层或底噪突跳时，用 `update_clip` 调整 `gain_db`、在切点补短 `fade_in_frames` / `fade_out_frames`，或分离/补充连续环境底噪与音效轨把过渡收平，不直接硬拼存在明显响度跳变的原音交付。

检查中发现切点附近的道具、姿态、空间或声音矛盾时，先用 `trim_clip`、`split_clip`、`remove_clip` 与音频调整在现有素材内处理并验收，剪辑解决不了再说明需要返修的片段。用户已交代由你决定时直接修改并报告改了什么；时间线修改可以撤销，不把已经发现的问题只写进交付说明。

## 镜头衔接检查

拼接相邻镜头时主动检查接缝；用户指出衔接不顺时，先定位相关的两个片段。以两侧实际素材和当前时间线为依据，提示词描述不能代替生成结果。

1. **同时检查两侧。** 读取前段末尾和后段开头的一段范围，用 `videos watch` 查看切点两侧连续画面，原素材的读取方式见[媒体检查](media.md)。先找到动作、姿态或构图变化的位置，再在候选切点附近加密采样，不只比较末帧与首帧。检查人物位置、动作阶段、视线与运动方向、道具和伤痕是否连续，以及两侧是否重复交代同一信息。每个判断注明素材与采样位置。
2. **比较可用切点。** 在现有素材内比较剪前段尾部、剪后段头部、两侧各剪一部分的方案，优先保留关键动作、反应和必要信息，去掉重复或无信息的停顿。不能只因某一帧不匹配就认定必须重生成，也不能因用户提出剪某一侧就未经检查断定可行。剪辑仍无法保持叙事连续时，再说明插入镜头或重生成需要补足什么；转场效果不能自动消除姿态、空间或事件矛盾。
3. **核对时间与关联轨道。** 区分原素材时间、素材入点和时间线帧号；按当前 fps 计算修改，并根据 apply 返回的 changes 和回读结果确认片段起点、素材入点、时长及后续片段位置。素材自带音频随片段裁切，独立对白、音效和字幕不会因此自动完成对齐，需按同一事件的新位置逐项核对。字幕需要整体前移或后移时使用 move_clip，不能用缩短字幕时长代替移动。若素材入点后移 1 秒、片段时间线起点不变，仍保留在片段中的同一事件会提前 1 秒，其对应字幕和独立音轨也应据此核对，而非保留旧位置后宣称同步。
4. **验收修改后的真实接缝。** 回读最新 revision 与片段位置，重新计算切点；用 `editing frames` 检查合成时间线，并用 `inspect_audio` 核对切点前后短区间的电平过渡，或对新预览用 `videos frames` 检查切点两侧。若后一段从第 F 帧开始，至少读取 F−1、F 及两侧邻近的有效帧，确认采样确实跨过接缝；不能沿用修改前的时间戳。原素材入点、时间线帧号与预览秒数要分别标明，不能把前段画面当成后段的证据。裁切或移位后还要检查对应字幕的出现与消失位置。
5. **按证据报告结果。** 只对实际检查过的画面和音频数据下结论，注明检查范围和待确认项。抽帧与电平统计可用于核对构图、姿态、道具、字幕和响度跳变，不能代替试听或完整播放证明动作流畅、台词准确与音画同步；交付时区分“时间线已组装”“画面与电平已核对”“播放与听音已验收”。

## 预览检查与清理

检查指定位置的构图、字幕和叠加效果，优先使用 frames：

```json
{"command":"editing","subcommand":"frames","options":{"editing_id":"{editing_id}","expected_revision":0,"frames":[0,23,24,47]}}
```

frames 必须包含 1..16 个整数帧号，范围是 0 到 total_frames - 1，按 read 返回的 fps 换算；空时间线不能检查。示例中的 revision 和帧号必须换成实际值。顺序与重复帧原样保留。命令固定读取该 revision 的时间线，合成主轨、可见叠加和字幕，保留缩放、透明度、淡入淡出效果；不修改工程或创建完整预览视频。

成功结果包含 editing_id、revision、fps、file_path、width、height、cells 和可直接查看的图片 content；cells 记录 label、frame 和 timestamp_ms。单取一帧时按 1080p 合成时间线；多帧使用预览规格。16 帧按 4×4 排列，拼图最长边不超过 2048 像素，保存为会话 JPEG。拼图随会话文件管理，不使用 cleanup 删除。

需要完整视频预览时使用 preview 检查实际结果是否符合用户预期，提供 editing_id 和最新 expected_revision。它生成 480p MP4；保存时间线和渲染成功都不代表剪辑质量达标。

```json
{"command":"editing","subcommand":"preview","options":{"editing_id":"{editing_id}","expected_revision":0}}
```

按[后台任务](operations.md)保留 run_id 并获取终态，检查 result.files 中实际返回的 file_path。按[媒体检查](media.md)核对预览。`videos metadata` 仅返回视频元数据，要用 `videos frames` 在开头、末帧之前的有效位置、切点前后和字幕出现位置提帧，观察返回拼图中的构图、衔接与字幕是否符合预期。按发现的问题重新读取时间线、修改并再次预览；不能凭文件名、时长或渲染成功宣称已经看过视频。

每轮检查结束后，主动用该预览任务返回的 run_id 调用 cleanup，并核对清理结果；无需等待用户另行要求。检查失败或放弃后也要清理已生成的预览。正在读取或提帧时先等待使用者完成，再清理；需要继续检查时重新生成预览。

```json
{"command":"editing","subcommand":"cleanup","options":{"run_id":"{preview_run_id}"}}
```

cleanup 只删除该已结束预览任务记录的会话视频及其副本；不接受任意文件路径，不删除原素材、已采用资产、其他任务的输出或时间线。重复清理安全，removed 列出本次删除的文件，missing 列出已不存在的文件；失败时如实说明并重试清理，不声称文件已删除。

需要把成片留在画布继续使用时，用 `Run editing export`，传剪辑工程的 `editing_id` 和最新 `expected_revision`。可选 `resolution` 为 `480p`、`720p`（默认）、`1080p`、`1440p`（2K）或 `2160p`（4K）。分辨率指定短边像素数，画幅沿用剪辑工程，字幕烧录进视频。按[后台任务](operations.md)跟踪返回的 `run_id`（完成会自动通知，无需循环 `wait`），并用终态 `result.output.node_id` 或 `result.output.node_path` 引用新节点。从剪辑编辑界面可以另存本地文件。

### 添加水印

1. 确定水印的素材、位置和显示时段。图形、Logo 或已有排版的制作署名用带真实透明区域的 PNG；背景不透明时，按[媒体加工](ffmpeg.md)的「图片去底」处理。纯文字可在独立文字轨上添加，不占字幕轨。
2. 读取工程，确认目标轨的时段空闲。图片用 `add_media` 放到 `overlay` 角色的叠加轨（默认 V2）；纯文字用 `add_text` 放到普通文字轨，没有时先用 `add_text_track`。再用 `trim_clip` 调整时长，用 `update_clip` 设置位置、大小和透明度。全片水印从第 0 帧覆盖到原片尾，不要延长成片。多个角标需同时出现时可用 `add_video_track` 添加叠加轨。
3. 用 `frames` 检查显示区间首尾及相邻帧，确认水印清晰、有边距，不遮挡字幕或人物。导出后抽查实际 MP4，不只凭时间线预览判断交付完成。

## 混音、嵌套、主体效果和工程交付

混音分析、应用、嵌套、主体效果和工程导出除 `clear_auto_mix` 外均通过后台任务返回结果。用 `operations wait` 或完成通知核对终态，同一工程的下一次修改使用最新 revision。

- 自动混音只分析独立对白与音乐轨。先核对轨道角色，混合原声需要先取得干净对白；不会分离人声。对白移动后音乐避让随之移动。新素材上轨后重新分析。应用后抽听对白与音乐交叠处。
- 插入子时间线前检查作品、主轨锁和循环引用。固定模式保留插入时的 1080p 音画快照。跟随模式在打开预览或渲染时解析最新子工程，保持父剪口和片长；子工程变短导致越界时先修整父片段。
- 对普通视频片段使用 `videos track` 返回的追踪 ID。效果选 `cutout`（透明抠像）、`blur`（虚化背景）、`mosaic`（主体马赛克）、`outline`（描边）、`follow`（跟随裁切）、`mask`（黑白蒙版）或 `clear`。应用后抽帧检查。遮挡或跟丢时先纠正追踪，再应用新结果。
- 需要继续剪辑时使用 `export_project`。交付整个目录，包含主文件、素材和报告。检查 `warnings` 和 `report_file`；有 `reference` 时同时交付对照成片。子工程和脚本可能已渲染为媒体，复杂效果以对照成片为准。生成工程文件不代表已在目标软件中成功打开。
