# 分镜与媒体节点、输入与生成

定位或选择片段时用 `/clips?view=summary`，可与 scene_id、episode_id 等筛选组合；批量审查提示词用 `view=full`，省略 view 仍返回完整列表。两种视图均支持分页，单条详情行为相同。

界面“分镜”对应已编入场次的图片或视频制作条目；“视频”“图片”“音频”对应制作画布的媒体节点。下文片段与 `/clips` 是同一制作资源的操作名称，不是剪辑时间线中的片段。

## 剧本场次与片段

通过 Read `/screenplay` 获取制作设置，用 Write 修改 `ratio`、`resolution`；派生的 `width`、`height` 只读。默认规格不覆盖已有片段；已有图片或视频条目的画幅、分辨率可通过 Write `/clips/{clip_id}` 修改 `ratio`、`resolution`，无需重建。图片条目未指定规格时使用 1:1、1K，不继承剧本的视频默认规格。剧本制作设置没有 `fps`。

用 Read `/clips?episode_id=…` 读取本集全部制作条目；只看分镜加 `is_storyboard=true`，只看独立媒体加 `is_storyboard=false`。`kind` 可进一步筛选 `video`、`image` 或 `audio`；如 `/clips?episode_id=…&is_storyboard=true&kind=video` 只返回本集视频分镜。单场使用 `/clips?scene_id=…`，需要时再加 `kind`。筛选先于分页，按返回的 `has_more` 读齐目标范围。

`is_storyboard` 是只读归属标记，随 `scene_id` 自动变化。空白、未生成或未采用结果的场内条目仍属于分镜，应说明待完善状态，不静默排除。分镜排序沿用场次及场内顺序；图片分镜不按视频默认时长计时，视频 `duration_ms` 合计仅表示计划时长，不能当作实测片长。

再读 `/clips/{clip_id}` 获取完整配置与 `inputs`。字段契约按需 Read `/_schema/clips`。

- Create `/clips`：场内片段指定 `scene_id`；独立制作内容指定 `episode_id`。`kind` 为 `video`、`image` 或 `audio`，创建后固定，默认 `video`。使用返回的 ID 和已创建的节点，不重复建立同内容片段。
- 片段可在同集调整场次与顺序，不能把原 ID 移到另一集。场次归属和 `sort_order` 决定场内视频排序，画布坐标不代表成片顺序。
- Write 更新字段，Edit 局部替换标题或提示词。修改提示词不自动修改剧本正文，正文变更也不自动刷新片段。片段内镜头只写在提示词中，不创建镜头资源。
- `/clips` 不支持直接 Remove；需要移除制作内容时按制作画布附件处理节点，先明确删除范围。

## 定位和配置

先读目标片段的详情，核对当前配置与 `inputs`。`provider_id` 与 `model_id` 成对设置或清空。用 `Run providers list` 定位渠道，再用 `Run providers models` 按 `provider_id`、`kind` 和所选 `model_id` 查询实际能力，核对时长、分辨率、画幅和参考模式。

视频的 `duration_ms` 按模型支持的整秒数换算为毫秒（如 6 秒写 6000），并与提示词的镜头时间范围核对。片段配置记录计划时长，成片时长以生成文件为准。

## 素材与输入关系

`Run assets list` 查询当前作品可用的素材（含全局共享素材；传 `type="audio"` 可列出已初始化的内置音色，标志为 `source="bundled"` 且 `shared=true`，可直接取 `id` 写入角色 `voices` 或作为参考音频绑定），options 可按 `type`、`search` 筛选；`Run assets read` 传 `id` 读取真实 ID、文件路径与规格。完整参数通过 `Run help assets` 查询。查看内容时将素材 `id` 传给 `asset_id`，用 `Run images view` 看图、`Run videos visualize` 查看视频概览、`Run audios listen` 听原声。区间参数和精查方式见「媒体处理与剪辑」的媒体检查附件。素材引用使用返回的 `id`，文件处理直接使用返回的 `file_path`，不要根据 ID 拼接文件名。外部文件先读取到会话副本，或按制作画布附件导入素材节点。

### 角色音色参考音频

角色缺少音色时，优先用音频模型生成一段参考音频并登记到角色 `voices`：

1. 用 `Run providers list` 和 `Run providers models`（`kind=audio`、`view=full`）核对可用音频模型（`available=true`）：排除纯音乐模型以及 `requires_instructions=true`、`requires_audio_reference=true` 或 `requires_voice=true` 且 `defaults.voice` 为空的模型（当前工具无单独的 `voice`/`instructions` 写入字段）。优先选能通过提示词描述声线的音频生成模型（`speech=false` 且 `requires_voice=false`）；若仅剩 `defaults.voice` 非空的语音合成模型，生成固定使用该默认音色，提示词只写试音台词（多角色需区分声线时可改由用户补充模型、在界面选择音色或改用内置音色）。没有可用模型时，先与用户确认是增加或配置模型，还是改用系统已有音色。
2. 按上文方式创建独立音频片段（`kind="audio"`），写入 `provider_id`、`model_id` 与提示词。
3. 调用 `Run production generate-audio` 提交生成，完成后回读片段确认采用的 `adopted_asset_id`；用 `Run audios listen` 试听验收，不合格则调整提示词或模型重试。
4. 读取角色后用 `Write /characters/{id}` 保留原有 `voices` 条目并追加 `{"asset_id":"<adopted_asset_id>","name":"<可读名称>"}`；角色图片输入的 `voice_asset_id` 即可选用该音色。

改用系统已有音色时，用 `Run assets list`（`type="audio"`）取内置音色的 `id`，按相同结构写入角色 `voices`，不再额外生成或导入。

`inputs` 是完整有序数组。修改前先读齐旧数组，只改获准调整的输入，保留其他项的 ID、顺序和用途。输入结构以片段的 schema 为准：`ref_type=asset` 指向素材 ID，`ref_type=node` 指向当前制作画布的来源节点 ID，不能用片段 ID 代替节点 ID。节点输入取来源当前采用的文件，来源换结果会影响后续生成。

### 优先连接已有画布节点

新增或获准重新绑定参考时，人物图、场景图等图片已经在当前制作画布的节点上，就优先使用 `ref_type=node`，让来源节点与目标节点形成输入连线。按 [制作画布](production-canvas.md) 读取当前画布节点；已有源节点 ID 时直接定位，只有资产 ID 时比对媒体节点的资产引用或图片片段的 `adopted_asset_id`，找到当前采用该图的来源节点。这一步比较 ID 与配置，不需要为了建立连线再读取图片像素；仅标题相同不能证明是同一来源。

使用来源的画布节点 ID 作为 `ref_id`，保留已有输入的 `id`、顺序和用途。节点必须属于同一画布，不能引用目标自身或形成循环；有多个匹配节点时，优先使用本次流程已明确的来源，仍无法区分就向用户确认，不任取第一个。

没有对应的可用画布节点，或用户明确要固定某张历史图片、不跟随节点换图时，才使用 `ref_type=asset`。不为制造连线重复创建已有图片节点，也不把节点引用声称为固定图片。只读取、解释或修改提示词文字时，不自动把已有资产引用转成节点引用。

已有输入沿用 `id`，新增输入分配新的唯一身份；`ref_id` 必须来自实际读取。视频的 `reference_mode` 按任务和渠道能力选择：

- **全参考模式（`reference`，参考新拍时优先选用）**：可同时发送 `reference_image`、`reference_video`、`reference_audio` 和角色音色，无媒体输入时按纯文本模式提交，且可按模型枚举自选 `ratio`。不绑帧角色时可直接由多参考驱动生成；需要锁定起始、结束或中间画面时，把对应图片设为 `first_frame` / `last_frame` / `middle_frame` role（无需切到 `first_last_frame`，也不必拆掉音色或其他参考）——应用提交时会自动将帧角色转为参考图，并把 `first_frame` 起始指令置于提示词最前、将 `middle_frame`/`last_frame` 指令附于提示词末尾。**该方式属于软首帧约束**：仅在绑定了首帧时生效，绑入后必须实看像素，确保 Shot 1 起始构图、景别与画风同该帧兼容，不靠首帧硬扭大跨度换景别或换画风。
- **首尾帧模式（`first_last_frame`）**：仅当当前模型只支持原生首帧／首尾帧，或定稿关键帧已锁定全部视觉元素且**不需要**普通参考图、参考视频、参考音频与角色音色时选用。走模型原生帧约束（无 `last_frame`/`middle_frame` 时自动按 `first_frame` 提交），只发送 `first_frame`、`middle_frame`、`last_frame`（以模型 `reference_roles` 中支持的帧角色为准）；其余普通参考保留但不发送，绑定角色音色会报 `voice_mode` 错误；若模型 `frames_require_adaptive_ratio=true`，`ratio` 须设为 `adaptive`。
- **AI 视频编辑（`video_edit`）／延长视频（`video_extend`）**：仅当查询的 `capabilities.modes` 包含对应值时使用。新建派生视频片段或复用已有派生草稿，绑定恰好一个 `reference_video` 指向源片，保留原节点。编辑可按模型能力加参考图和音频；延长仅在 `supports_extension_references=true` 时可加。两种模式都不传帧角色。
  - 编辑时长和画幅跟随源片，`duration_ms` 仍是计划毫秒数，不写 -1。Seedance 专用编辑模式按 `min_edit_source_duration_ms` 和 `references.video.max_duration_ms` 核对源片。
  - 延长设 `ratio=adaptive`，按模型可选时长填写 `duration_ms`（如 8 秒写 8000），从编辑切换过来时也要核对该字段，提示词写明方向和新增内容。仅靠提示词编辑或续拍的 Seedance 2.0 系列使用全参考并绑定源视频。

切换模式后核对实际发送的输入，不静默丢弃用户期待保留的参考，不建立循环依赖。需要从现有视频获取正式帧、派生图片或切分宫格素材时，读取 [制作画布](production-canvas.md)；取得派生素材后仍须按本附件绑定 inputs。Write 片段的 `inputs` 更新输入关系；连线是这些关系的展示，不向只读 edges 集合写入。

参考缩略图可能来自素材引用，画布节点连线由节点引用生成。

## 文本输入

文本输入使用 `role=prompt`，只能通过 `ref_type=node` 引用当前画布的文本节点，目标必须是视频、图片或音频生成节点。它不占参考图数量，也不作为媒体文件发送。

在提示词中用 `<ref input_id="…" label="…" />` 可以把文本放到指定位置，同一输入可引用多次。未被标签引用的文本按 `inputs` 顺序放在提示词开头，空文本展开为空；标签的显示名取文本节点标题。先读取文本正文，再连线或更新输入，避免把未核对的说明加入生成。

修改文本只影响下一次生成，已提交任务继续使用原提示词快照。

文本节点放在画布上不等于已发送，必须绑定为目标片段的文本输入。既已引用正文，就不再手工复制同一段内容；重复标签也会重复展开。生效风格的前后缀按视觉风格附件说明自动加入请求。区分“内容已进入请求”与“模型实际遵守”，不能从连线或发送成功推断生成质量。

## 人物与地点图集名称

图片条目的 `title`、素材名称与人物／地点图集的 `photos.name` 分别维护。用真实 `asset_id` 定位图集中的目标图片。

用 Read `/characters/{id}/photos` 或 `/locations/{id}/photos` 读取完整图集，再通过同一路径的 Write `value` 提交完整数组。按 `/_schema/characters`、`/_schema/locations` 的 photos 契约保留各项 `asset_id`，只改目标项的 `name`；保留未改项和原顺序，不为重命名移除图片、重建资产或改变节点采用结果。尚未取得真实图片资产时只命名节点草稿，不伪造图集条目。命名内容按「剧本制片」的图片资产与参考附件选择。

## 提示词中的引用

`<ref input_id="…" label="…" />` 指向 `inputs` 中的输入身份。`input_id` 负责关联，`label` 仅用于显示，不能据此推断素材内容。

提示词中的引用可以增删、重复、改名或替换；标签语法必须正确，`input_id` 必须对应有效输入，素材来源必须存在。新增或更换素材输入时，先核对真实来源，再把完整 `inputs` 与一致的 `prompt` 放在同一次 Write 中提交。标签只能引用提交后的有效输入；不能只写标签或 `@名称` 假装已绑定素材，也不能改成供应商槽位编号。

引用校验失败时按报错修正本次变更，保留无关引用，不删标签绕过错误。

## Seedance 合规校验

「Seedance 合规校验」即 `Run assets certify`：把图片素材认证进渠道私域素材库。Seedance 会拦截有风险的人像参考图，认证通过后该渠道的视频生成直接引用已认证素材。

- 只在用户要求，或参考图因人像被拦截后征得用户同意时执行：认证会把图片交给渠道并占用其素材库配额。
- 渠道从 `Run providers list` 中 `asset_certification=true` 的项里选，优先用将要生成该视频的分镜所配置的渠道；有多个且无法确定时先问用户。
- 提交后状态为 processing，用 `Run assets read` 查看 certifications，直到 active 或 failed。failed 时如实报告 error_code，不自动重试。
- 认证在素材与渠道上生效，不需要改分镜输入或提示词；提示词中的参考引用仍保留应用的 `<ref input_id="…" label="…" />` 标签，不手写成「图片1」等编号。

## 生成与结果采用

生成前按实际画面依赖排定提交顺序：需继承前段实拍结果（源视频延长、取前段出点帧作首帧，或经图片生成／派生转为下段目标关键帧）的片段串行推进，读取 `inputs` 只用于核对就绪状态、不凭未绑首帧倒推可并发；不依赖前段实拍结果的片段（无论多图参考直出还是已定稿首帧关键帧），输入齐全后均可并行提交。

用出点帧串行承接时：先提交前段并验收采用结果，再按需截出清晰出点帧直连、作为普通参考图，或先转生下段目标机位关键帧；若写入 `first_frame`（支持全参考时保持 `reference_mode: reference` 保留音色与其他参考），须实看首帧并同步对齐起始提示词后再提交下一段。已有可用采用结果时可直接取帧。

用户要求生成时，先保存本次片段配置与输入的变更。若当前流程或已启用的审查机制要求生成前审查（且用户未要求跳过），须在保存后先完成该片段的开工前审查并等待放行结论，有硬伤先修订复审，通过后再调用与 `kind` 对应的 `Run production generate-image`、`generate-video` 或 `generate-audio`；严禁对同一片段把开工前审查与生成并行提交，也不得先提交生成再事后补审。options 必填 `clip_id`。视频生成还支持下述草稿参数；图片和音频不接收这些参数。例如：

```json
{"command":"production","subcommand":"generate-video","options":{"clip_id":"{clip_id}"}}
```

视频先预览再出高清时：

- 先用 `Run providers models` 使用 provider_id、kind=video、model_id 精确查询片段所选渠道与型号，要求 `available=true` 且 `capabilities.supports_draft=true`；草稿与高清规格、有效期见 `capabilities.draft`。能力未知或不支持时，不尝试草稿参数。
- 生成草稿：`generate-video` 的 options 增加布尔 `draft: true`（默认 false）。这是本次生成的选项，不修改片段保存的清晰度；草稿也是付费生成。
- 草稿转高清：同一命令传 `draft_task_id`，复制当前片段生成记录中的本地 `id`，不能传 `run_id` 或供应商任务 ID。`draft: true` 与 `draft_task_id` 互斥。只接受当前片段已完成且仍可生成高清的草稿，使用原草稿的服务商、提示词、输入、时长和画幅，不使用片段后来修改的配置；高清另行计费。

```json
{"command":"production","subcommand":"generate-video","options":{"clip_id":"{clip_id}","draft":true}}
{"command":"production","subcommand":"generate-video","options":{"clip_id":"{clip_id}","draft_task_id":"{draft_task_id}"}}
```

生成记录和完成回执包含 `draft`、`draft_task_id`；视频另有 `draft_expires_at`、`can_complete_draft`、`draft_completion_blocked_reason`。到期时间按提交时间估算，最终以上游响应为准。不可生成时按返回原因处理，不重复提交绕过限制；同一草稿已有未结束的高清任务（含 `action_required`、`submission_unknown`、`reconciliation_required`）时，系统也会拦截再次转高清，先说明原任务状态，由用户在界面任务记录中处理。草稿过期后本地视频仍能播放、采用和导出。

草稿和高清成功后均按最新结果规则自动采用；高清生成期间保留当前采用的草稿，完成后可手动切回历史草稿。

普通生成和草稿生成使用已保存配置，不在 options 中临时塞入 prompt、模型或输入。查询进度用返回的 `run_id` 或生成记录，不要为查进度调用生成命令。再次调用生成命令会发起新尝试；同一片段仍在准备、上传、提交、运行或保存时，系统会拒绝新尝试。

返回后台回执后，主会话会在完成或失败时自动通知，无需循环等待；需要查询、取消或短时等待时，按「媒体处理与剪辑」的后台任务附件使用对应 `run_id`。片段的 `generations` 列表返回状态、模型、创建时间、结果文件及 `result_applied` 等摘要；核对生成时的提示词和参考输入时，沿列表返回的记录 `path` 读取单条详情中的 `request`，也可读取该路径下的 `/request`。请求快照只在详情中返回；生成记录的 ID 不能当作运行 ID。

遇到 `action_required`、`submission_unknown` 或 `reconciliation_required` 时，先查原任务记录（`status`、`error_code`、是否已有产物）并向用户说明状态：

- `submission_unknown` 或已提交但结果待确认的任务，重新提交可能造成重复计费。
- `action_required` 可能尚未提交（如提交前配置变更），也可能已有远端任务或本地产物但等待已中断、取回或登记失败；后者提醒用户可优先在界面处理原任务。

普通生成／草稿生成未被拦截时，由用户确认是否重新提交；用户明确同意后再提交。草稿转高清被 `draft_active_task` 拦截时，不重复提交。

生成完成后仍须核对片段当前采用的素材，不能把任务完成当成已采用。

交付区分配置已保存、任务已提交、结果已生成、结果已采用。仅写提示词时不发起生成，失败或取消不宣称成片完成。

参考素材上传因 `reference_storage` 失败时，按「系统管理」的 `references/settings.md` 打开存储设置，由用户完成配置后再继续；不要据此更换渠道或删除参考输入。

### 采用已有素材或本地文件

先读目标片段，核对 `kind` 和当前采用结果。批量回填时先将每个源文件对应到目标片段的 `path`，只对有歧义的项询问用户，不按导入成功的顺序配对。

已有匹配素材时，直接使用 `Run assets list/read` 返回的 `id` 或生成记录的 `result_asset_id`。只有文件路径时，按[制作画布](production-canvas.md)的“把已有文件加入画布”自行导入，取素材节点的 `ref_id`，无需用户抄录 ID。确认素材类型与片段一致后，逐项 Write：

```json
{"path":"{目标片段的 path}","fields":{"adopted_asset_id":"{素材 ID}"}}
```

`adopted_asset_id` 不接受文件路径或节点 ID，设为 null 会清除采用结果。导入失败时保留原结果，写入失败时保留素材 ID 供重试。写后 Read 片段，核对 `adopted_asset_id` 与目标素材 ID 一致，分别报告已采用和未完成的项。
