# 图片、音频与视频检查

选择需要的内容，直接调用 `Run`。来源在 `options` 中二选一，另一个键省略。

- `asset_id` 取自当前作品或共享素材的真实 ID，例如 `assets list` 或 `assets read` 返回的 `id`。不要把 ID 当文件名。
- `path` 使用文件路径或工具返回的 `file_path`。相对路径从当前作品文件目录起算。桌面端绝对路径需要读取授权，移动端仅接受作品内相对路径。共享素材优先传 `asset_id`。

时间区间使用整数毫秒，包含 `start_ms`，不含 `end_ms`。从媒体开头计时，时间点和区间不能越界。不知道时长时先查规格。查看剪辑时间线用 `editing frames`，查看代码合成的指定帧用 `compose frames`。已有预览文件时，按文件自身的时间用下列命令检查。

| Run 命令 | 除来源外的参数 | 获取的内容 |
|---|---|---|
| `images inspect` | 无 | 原图宽高、格式、文件字节数 |
| `images view` | 无 | 可直接查看的图片 |
| `audios metadata` / `videos metadata` | 无 | 对应类型文件的容器与流规格 |
| `audios inspect` | `start_ms`、`end_ms`，可选 `window_ms` | 最多 10 秒，分窗峰值和 RMS（dBFS，零电平为 null），以及峰值不高于 −60 dBFS 的连续窗口。窗口默认 100 毫秒，范围 10–1000 |
| `audios visualize` | `start_ms`、`end_ms` | 最多 600 秒，波形、声谱图和 RMS 电平曲线 |
| `audios listen` | `start_ms`、`end_ms` | 最多 60 秒，实际声音 |
| `videos inspect` | `start_ms`、`end_ms` | 最多 60 秒，候选切点 `scene_cuts_ms`、低变化区间 `static_spans`、变化峰值 `change_peaks` |
| `videos visualize` | `start_ms`、`end_ms` | 最多 60 秒，自适应选取至多 16 个画面生成概览拼图，返回候选切点和选帧原因 |
| `videos watch` | `start_ms`、`end_ms`，可选 `offset` | 最多 10 秒，按原视频顺序连续查看，每页最多 16 帧，保留实际 `timestamp_us` |
| `videos frames` | `timestamps_ms` | 按指定位置查看 1–16 帧，保留请求顺序和重复位置 |

Codemode 可用 `inspect` 和 `metadata` 批量分析数据。图片、拼图、原声均在 Codemode 外直接调用，分别需要模型支持图片或音频输入。音频区间命令也可读取视频的第一条音轨。核对台词、音色或音画同步时用 `audios listen` 听相同区间的声音。

## 看视频

先用 `videos visualize` 了解内容，无需先调 `inspect`。两者最多每秒扫描 8 帧，`scanned_frames` 是扫描数量，`cells` 才是实际送看的画面。短暂动作可能落在采样间隔内，切点只定位到采样时刻。检查闪帧、道具消失或末帧时用 `watch` 复查短区间。返回 `has_more=true` 时保持来源和区间不变，将 `next_offset` 原样传给 `offset`，单位是帧，首次省略。连续拼图不含声音。

```json
{"command":"videos","subcommand":"visualize","options":{"asset_id":"{asset_id}","start_ms":0,"end_ms":8000}}
```

```json
{"command":"videos","subcommand":"watch","options":{"path":"{file_path}","start_ms":3000,"end_ms":3500}}
```

已知位置用 `frames`。传非负整数毫秒，严格小于视频时长。取指定时间或之后首个可解码画面，`cells[].timestamp_ms` 记录请求位置，位置后无画面时会报错。只取一个位置可检查细节，最长边超过 2048 像素才缩小。检查拼图是会话 JPEG，不能直接当成正式首尾帧素材。

```json
{"command":"videos","subcommand":"frames","options":{"path":"{file_path}","timestamps_ms":[0,1000,3000]}}
```

## 主体追踪

macOS 和 Windows 本地追踪使用作品视频的 `asset_id`。首次处理需下载约 83 MB 模型，随后可以离线处理。先检查目标帧；坐标是未裁剪、按显示方向摆正的原画面比例，左上为 (0,0)，右下为 (1,1)。帧号从原视频首帧 0 起算，变帧率素材不能按剪辑帧率换算。

- `videos track` 传 `asset_id` 和 `keys`。每个锚点含 `frame`，以及 `box: [左,上,右,下]` 或 `points: [[x,y,1]]`（1 选中，0 排除）。同一帧的点合并到一个锚点。首次选中后向前后追踪整段原片。
- `videos inspect_track` 传原 `asset_id` 和 `track_id`。返回 `frame_count` 和 `frames`（frame、time_us、box，丢失为 null）。可传 `offset` 和 `limit`（默认 16，最多 200）。检查遮挡和快速运动处。
- `videos correct_track` 传同一素材、原 `track_id` 与纠正用的 `keys`。同帧替换，其余锚点保留。使用结果中的新 `track_id`。

追踪和纠正在后台执行，等待任务成功再使用 `track_id`。保留时间线效果用剪辑命令。需要派生到原画布时用 `production subject-effect`，传原视频 `node_id`、`track_id` 和 `effect`（白底抠像 cutout、黑白蒙版 mask、背景虚化 blur、主体马赛克 mosaic、白色描边 outline、跟随裁切 follow）。换源后重新定位，不复用其他视频的坐标。
