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
| `frames` | 必填 `compose_id`、`frames`（1–16 个帧号整数），可选 `revision`、`scale`（0.25–1.0）。秒级渲染指定帧拼图并直接返回图片供视觉验收与微调 |
| `preview` | 必填 `compose_id`，可选 `revision`、`scale`（0.25–1.0，默认 0.5）、`start_sec`（默认 0）、`end_sec`（默认片尾）。后台渲染原时间线中与 `[start_sec, end_sec)` 相交的完整帧和对应音频。局部预览结果包含对齐到帧的起止秒数 |
| `export` | 必填 `compose_id`，可选 `revision`、`episode_id`。后台渲染全分辨率 MP4 并导出为作品视频资产与画布节点 |

## 推荐工作流

1. 用 `Run videos metadata/frames` 查看素材构图与时间点，用 `Run audios inspect` 读取 `beat_peaks_ms` 重拍位置。
2. 按需用 `Run compose spec` 核对参数和单位。让同一动作的画面、文字与声音共用关键点。需要保留界面细节时，先从原素材裁出局部，再叠加动画。
3. 用 `write` 保存自包含脚本，检查 `diagnostics`。中间场景用 `validate` 指定从 0 开始的帧号。失败时按 `details` 中的帧号、字段或 `edit_index` 定位。
4. 用 `frames` 核对构图，运动节奏和音画衔接用局部 `preview` 检查。微调优先用 `patch`，如 `edits: [{old_text: "const delay = 8;", new_text: "const delay = 5;"}]`。遇到版本冲突先 `read` 最新源码，再按当前内容调整。
5. 确认效果后，对已验收的 `revision` 执行 `export`。后台任务按「后台任务」附件核对终态和实际文件。
