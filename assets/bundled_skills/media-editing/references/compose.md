# 代码驱动视频合成（Compose）

需要高精度动效、录屏局部缩放与圆角包装、打字机重排、曲线变速、横转竖动态追踪裁切、内置 GPU Shader 转场（剑光劈裂、动感模糊、色散、调色）或程序化合成音效时，使用 `Run compose`。常规多轨粗剪与可继续编辑的时间线使用 `Run editing`。

## 命令一览

| subcommand | options 与说明 |
|---|---|
| `spec` | 可选 `topic`（默认 `core`，可选 `drawing`、`stdlib`、`motion`、`shaders`、`mesh`、`audio`、`examples`）。查询 Layer 1 正交原语、Layer 2 `std.*` 标准库与可组合 GPU 着色器参数 |
| `list` | 分页查看当前作品已保存的合成脚本摘要。可选 `offset`、`limit` |
| `read` | 必填 `compose_id`，可选 `revision`（默认最新版）。读取完整源码与诊断 |
| `write` | 必填 `name`（1–60 字符）、完整 `source`（JS 代码）。修订已有脚本时同时传 `compose_id` 和当前 `expected_revision`。保存前自动校验配置、按默认五点采样检查绘制指令，并校验音频计划 |
| `patch` | 必填 `compose_id`、`expected_revision` 和 `edits: [{old_text, new_text}, ...]`。对基准版本做 1–128 处精确替换。每段原文非空、只出现一次且互不重叠。替换后按 `write` 的规则校验，全部成功才生成一个新版本，保留名称 |
| `validate` | 传未保存的 `source` 或已保存的 `compose_id`（可选 `revision`）。默认从第 0 帧到末帧取 0%、25%、50%、75%、100% 五个位置，四舍五入到帧号并去重。可传非空 `frames` 数组检查指定帧，或传 `all_frames: true` 检查全片。校验脚本、绘制指令和音频计划，编译自定义着色器，不发布、不渲染画面 |
| `frames` | 必填 `compose_id`、`frames`（1–16 个帧号整数），可选 `revision`、`scale`（0.25–1.0）。秒级渲染指定帧拼图并直接返回图片供视觉验收与微调 |
| `preview` | 必填 `compose_id`，可选 `revision`、`scale`（0.25–1.0，默认 0.5）、`start_sec`（默认 0）、`end_sec`（默认片尾）。后台渲染原时间线中与 `[start_sec, end_sec)` 相交的完整帧和对应音频。局部预览结果包含对齐到帧的起止秒数 |
| `export` | 必填 `compose_id`，可选 `revision`、`episode_id`、`video_codec`（默认 `h264`，也可选 `hevc`）。后台渲染全分辨率 MP4 并导出为作品视频资产与画布节点 |

## 为剪辑时间线编写脚本

按输入选择 `config.role`。要绑定到剪辑工程，`config.sources` 中的外部素材都用当前作品的 `asset_id`。时间线已有画面由 `ctx.drawInput` 提供，无需导出中间视频。

- `clip`（默认）生成独立片段，可含音频，也可单独抽帧、预览和导出。
- `effect` 处理单个片段或一段已合成画面。用 `ctx.drawInput('input', options)` 绘制输入，options 接受 saveLayer 参数。按区间内经过的时间采样脚本，超过脚本时长保持最后一帧的动画状态。
- `transition` 处理相邻镜头。用 `ctx.drawInput('from')`、`ctx.drawInput('to')` 绘制两侧输入，`ctx.progress` 从 0 到 1 映射到脚本首尾。检查起点只显示前镜头，终点只显示后镜头。

在 `config.params` 声明最多 64 个可调参数。名称以英文字母开头，后续允许英文字母、数字和下划线，总长至多 64。每项必填 type、default，可选 label。number 必须定义有限的 min < max，默认值及覆盖值均须在范围内。另支持 string（最多 4096 字符）、boolean、color（井号后 6 或 8 位十六进制）。画面用 `ctx.params` 取当前值，音频用 `audio.params` 取静态值。

例如，需要保留片段构图并让冲击强度可调时，用一个 effect 暴露 amount。将其绑定到剪辑工程，比较 amount 为 0 和峰值时的画面，以确认只有指定区间发生变化。

```js
compose({
  config: {
    role: 'effect', width: 1080, height: 1920, fps: 24, durationFrames: 24,
    params: { amount: { type: 'number', min: 0, max: 1, default: 0, label: '冲击强度' } }
  },
  renderFrame(ctx) {
    ctx.drawInput('input', {
      effects: [{ type: 'radialBlur', center: [0.5, 0.5], strength: 0.25 * ctx.params.amount }]
    });
  }
});
```

effect 与 transition 只处理画面，不添加音频事件。用 `compose write` 或 `patch` 保存，按需 `validate`，在 `editing apply` 中绑定。验收和导出通过 `editing frames`、`editing preview`、`editing export` 完成。脚本独立渲染的命令仅适用于 clip。

## 密集网格与粒子动效的写法

桌面端需要逐像素图案、单输入滤镜或双输入合成时，查 `shaders` 的 `gpu.fragment`。需要密集规则网格变形或逐顶点光照时，查 `mesh` 的 `gpu.mesh` 和 `ctx.drawMesh`。在帧回调外注册程序和静态属性，逐帧只传动态参数。先用 `validate` 编译，按 `details.shader`、`stage`、`line` 修正 GLSL，再抽帧检查坐标、透明度与拼接处。移动端或跨平台作品使用内置效果和 JS 绘图。

两幅画面需要互相采样时，用 `gpu.fragment({inputs:['from','to'], ...})` 声明两路输入，在 `ctx.drawShader` 中传入同名绘制回调。转场用 `sampleFrom(uv)` 和 `sampleTo(uv)` 读取两侧画面，直接使用已缓动的 `progress`。独立片段可以组合任意两个场景，片段特效可以把原画面与置换贴图组合。每次调用要绘制两张输入纹理和一张输出纹理，局部效果用 `rect` 限定范围。转场绑定后在时间线抽查首尾帧和中间帧，核对画面顺序与透明边缘。

剑光劈字可用两次 `ctx.clipPath` 沿同一条斜线分区绘制标题，两半向反方向平移。用 `ctx.drawShader('beamGlint', ...)` 沿切口扫光，配合线状 `std.motion.emitter` 发射火花。抽查切开前、扫光经过和分离后的画面，核对光束和切口是否重合。

写逐顶点或逐粒子循环时，先按数据的变化频率安排计算。

- 在 `renderFrame` 外预计算固定的网格索引、基础坐标和只依赖初始位置的三角函数值。每帧共用的旋转角正弦、余弦算一次，逐行共用的量放在内层循环外。循环内复用中间结果，避免为每个点创建临时数组。
- 两种效果线性混合时，权重为 0 或 1 就只算可见的一侧。过渡期间才计算两侧的位置和颜色，先插值再量化。
- `ctx.drawVertices`、`ctx.drawParticles` 和 `ctx.drawAtlas` 会在调用时复制传入的数值型 TypedArray。可在帧回调外分配工作缓冲区，按索引直接填充。例如粒子数量变化时，用 `items.subarray(0, count * stride)` 只提交有效记录。每次根据当前帧或时间写全动态值，确保跳帧、倒序和重试都能复现同一画面。

优化已有脚本时，先保持分辨率、帧率、网格密度和粒子数量不变，抽查过渡前后及中间帧。比较导出速度时使用相同素材和输出设置，单独报告整片耗时。

## 推荐工作流

1. 使用外部素材时，按需用 `videos metadata` 和 `videos frames` 查看构图与时间点，用 `audios inspect` 读取 `beat_peaks_ms` 起音位置。纯脚本动画可直接从合成规范开始。
2. 按需用 `Run compose spec` 核对参数和单位。让同一动作的画面、文字与声音共用关键点。需要保留界面细节时，先从原素材裁出局部，再叠加动画。
   多属性关键帧、沿路径运动、形状变形与阵列、粒子发射和透视相机查 `motion`。用 `std.motion` 和 `std.shape` 在帧回调外创建曲线、轮廓和发射器，按帧号或秒数采样。用 `std.camera.perspective` 做分层视差时，把平面放在同一次 `cam.draw` 中按深度排序。
   卡片分栏与角标定位查 `stdlib` 的 `std.layout.flex`、`std.layout.align`。做云雾、胞状纹理或流动扭曲时，先查 `shaders` 的 `noise`、`fbm`、`voronoi` 和 `flowDisplacement`，避免在 JS 中逐点模拟。
   文字、光效、图表和转场查 `stdlib` 的 `std.text`、`std.fx`、`std.chart` 和 `std.transition`。逐字出现用 `std.text.typewriter`，多行歌词扫色用 `std.text.karaoke`。用 `ctx.beat` 读素材起音和分频能量时按 `audio` 传入源时间。固定背景与装饰可用 `drawing` 的 `ctx.staticLayer`，变换放在外层。
3. 用 `write` 保存自包含脚本，检查 `diagnostics`。用 `diagnostics.validated_frames` 确认采样范围。对采样未覆盖的短暂动效，用 `validate` 指定帧号或传 `all_frames: true`。失败时按 `details` 中的帧号、字段或 `edit_index` 定位。
4. 对独立片段，按需验收当前 `revision`，优先复用已有预览。只看构图、文字或已知转场时，直接用 `compose frames` 指定帧号。检查连续动作或音画同步时，缺少对应版本的预览才用 `compose preview` 渲染需要的区间，按「后台任务」核对完成状态、版本与 `result.files` 中已交付的 `file_path`。
5. 按「媒体检查」用该 `file_path` 作为 `path`。拼图和原声需要在 Codemode 外直接调用 `Run`。看整体内容用 `videos visualize`，检查快速转场、闪帧用 `videos watch`，定点复查用 `videos frames`，查音量与起音用 `audios inspect`。只对实际看过的画面和检查过的区间下结论。
   局部预览从文件的第 0 毫秒开始计时。原片时间减去返回的 `start_sec` 再换算为毫秒。例如预览从原片第 4 秒开始，查看原片第 5 到第 6 秒时传 `start_ms:1000, end_ms:2000`。概览每次最多 60 秒，逐帧和音频检查每次最多 10 秒，按实际文件时长分段。
6. 微调优先用 `patch`，如 `edits: [{old_text: "const delay = 8;", new_text: "const delay = 5;"}]`。版本冲突先 `read` 最新源码。修改后重新核对受影响的区间，按脚本角色通过对应命令导出已验收的版本，核对最终产物。
