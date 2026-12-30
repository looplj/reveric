# 代码驱动视频合成（Compose）

需要高精度动效、录屏局部缩放与圆角包装、打字机重排、曲线变速、横转竖动态追踪裁切、内置 GPU Shader 转场（剑光劈裂、动感模糊、色散、调色）或程序化合成音效时，使用 `Run compose`。常规多轨粗剪与可继续编辑的时间线使用 `Run editing`。

## 命令一览

| subcommand | options 与说明 |
|---|---|
| `spec` | 可选 `topic`（默认 `core`，可选 `drawing`、`stdlib`、`motion`、`shaders`、`audio`、`examples`）。查询 Layer 1 正交原语、Layer 2 `std.*` 标准库与可组合 GPU 着色器参数 |
| `list` | 分页查看当前作品已保存的合成脚本摘要。可选 `offset`、`limit` |
| `read` | 必填 `compose_id`，可选 `revision`（默认最新版）。读取完整源码与诊断 |
| `write` | 必填 `name`（1–60 字符）、完整 `source`（JS 代码）。修订已有脚本时同时传 `compose_id` 和当前 `expected_revision`。保存前自动校验配置、首尾帧 DrawList 与音频计划 |
| `patch` | 必填 `compose_id`、`expected_revision` 和 `edits: [{old_text, new_text}, ...]`。对基准版本做 1–128 处精确替换。每段原文非空、只出现一次且互不重叠。替换后按 `write` 的规则校验，全部成功才生成一个新版本，保留名称 |
| `validate` | 传未保存的 `source` 或已保存的 `compose_id`（可选 `revision`）。默认检查首尾帧，可传非空 `frames` 数组检查指定帧，或传 `all_frames: true` 检查全片。只校验脚本、绘制指令和音频计划，不发布、不渲染画面 |
| `inspect` | 与 `validate` 使用相同的脚本选择方式。默认均匀抽查最多 16 帧，可传 1–16 个 `frames` 或 `all_frames: true`。渲染缩略图并检查全片混音，返回 `checked_frames`（超过 16 帧时用首尾均包含的 `checked_range`）、`transition_frames`、`review_frames`、`issues` 和 `issue_count`。转场帧和画面提示各列前 64 项。全片检查逐帧渲染，耗时随片长增加 |
| `frames` | 必填 `compose_id`、`frames`（1–16 个帧号整数），可选 `revision`、`scale`（0.25–1.0）。秒级渲染指定帧拼图并直接返回图片供视觉验收与微调 |
| `preview` | 必填 `compose_id`，可选 `revision`、`scale`（0.25–1.0，默认 0.5）、`start_sec`（默认 0）、`end_sec`（默认片尾）。后台渲染原时间线中与 `[start_sec, end_sec)` 相交的完整帧和对应音频。局部预览结果包含对齐到帧的起止秒数 |
| `export` | 必填 `compose_id`，可选 `revision`、`episode_id`。后台渲染全分辨率 MP4 并导出为作品视频资产与画布节点 |

## 推荐工作流

1. 用 `Run videos metadata/frames` 查看素材构图与时间点，用 `Run audios inspect` 读取 `beat_peaks_ms` 重拍位置。
2. 按需用 `Run compose spec` 核对参数和单位。让同一动作的画面、文字与声音共用关键点。需要保留界面细节时，先从原素材裁出局部，再叠加动画。
   多属性关键帧、沿路径运动、形状变形与阵列、粒子发射和透视相机查 `motion`。曲线、轮廓和发射器放在帧回调外创建，按帧号或秒数采样。用 `std.camera3D` 做分层视差时，把平面放在同一次 `cam.draw` 中按深度排序。
   文字动效和场景转场查 `stdlib` 的 `std.animatedText`、`std.transition`。用 `ctx.beat` 读素材起音和分频能量时按 `audio` 传入源时间。固定背景与装饰可用 `drawing` 的 `ctx.staticLayer`，变换放在外层。
3. 用 `write` 保存自包含脚本，检查 `diagnostics`。中间场景用 `validate` 指定从 0 开始的帧号。失败时按 `details` 中的帧号、字段或 `edit_index` 定位。
4. 用 `inspect` 定位文字截断、越界、拉伸、黑帧、重复画面、高绘制成本、静音或削波提示。只对报告已检查的画面下结论，抽样重复不代表中间一直静止。对照创作意图排除有意的留黑、静帧或入场动画。按 `frame` 和 `op_index` 定位绘制指令，用 `review_frames` 补看检测到的转场起点、中点、终点及相邻帧。用 `frames` 核对构图，运动节奏和音画衔接用局部 `preview` 检查。微调优先用 `patch`，如 `edits: [{old_text: "const delay = 8;", new_text: "const delay = 5;"}]`。遇到版本冲突先 `read` 最新源码，再按当前内容调整。
5. 确认效果后，对已验收的 `revision` 执行 `export`。后台任务按「后台任务」附件核对终态和实际文件。
