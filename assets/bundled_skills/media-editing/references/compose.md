# 代码驱动视频合成（Compose）

需要高精度动效、录屏局部缩放与圆角包装、打字机重排、曲线变速、横转竖动态追踪裁切、内置 GPU Shader 转场（剑光劈裂、动感模糊、色散、调色）或程序化合成音效时，使用 `Run compose`。常规多轨粗剪与可继续编辑的时间线使用 `Run editing`。

## 命令一览

| subcommand | options 与说明 |
|---|---|
| `spec` | 可选 `topic`（默认 `core`，可选 `drawing`、`stdlib`、`motion`、`shaders`、`audio`、`examples`）。查询 Layer 1 正交原语、Layer 2 `std.*` 标准库与可组合 GPU 着色器参数 |
| `list` | 分页查看当前作品已保存的合成脚本摘要。可选 `offset`、`limit` |
| `read` | 必填 `compose_id`，可选 `revision`（默认最新版）。读取完整源码与诊断 |
| `write` | 必填 `name`（1–60 字符）、完整 `source`（JS 代码）。修订已有脚本时同时传 `compose_id` 和当前 `expected_revision`。保存前自动校验配置、首尾帧 DrawList 与音频计划 |
| `frames` | 必填 `compose_id`、`frames`（1–16 个帧号整数），可选 `revision`、`scale`（0.25–1.0）。秒级渲染指定帧拼图并直接返回图片供视觉验收与微调 |
| `preview` | 必填 `compose_id`，可选 `revision`、`scale`（默认 0.5）。后台快速渲染预览 MP4 |
| `export` | 必填 `compose_id`，可选 `revision`、`episode_id`。后台渲染全分辨率 MP4 并导出为作品视频资产与画布节点 |

## 推荐工作流

1. 用 `Run videos metadata/frames` 查看素材构图与时间点，用 `Run audios inspect` 读取 `beat_peaks_ms` 重拍位置。
2. 先读 `Run compose spec` 核对 `ctx` 绘图原语、样条函数（`pchip`、`cubicSpline`、`hermiteSpline`）与 `audio` 混音 API。
3. 用 `Run compose write` 写入自包含 JS 脚本，检查返回的 `diagnostics`。
4. 用 `Run compose frames` 抽取关键转场、打字机、构图追踪帧拼图视觉验收，迭代修订脚本直到构图与动效到位。
5. 用 `Run compose preview` 或 `Run compose export` 启动后台渲染，并按「后台任务」附件等待完成和核对输出。
