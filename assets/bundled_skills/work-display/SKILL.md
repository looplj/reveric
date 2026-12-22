---
name: 可视化展示
when_to_use: 在作品对话里查看、对照、复盘、盘点、验收或定位角色、章节、大纲、伏笔、世界观、制作画布、画布节点与媒体素材，交付刚创建或生成的作品资源，或用指标卡、统计图表、时间轴、热力矩阵呈现已核实数据时使用，优先用可视化组件代替纯文本罗列。
description: 用可点击打开的只读业务卡片引用当前作品真实资料，或用指标卡、柱状/横向条形/堆叠柱/折线/环形/雷达图、区间时间轴与热力矩阵呈现已核实的统计数据。
agent_scopes: [chat]
---

# 可视化展示

仅用于只读展示，不创建或修改作品。卡片必须引用当前作品内已核实的真实 ID，指标与图表必须使用已核实的数值并写明统计范围与单位；缺少依据先查证，无法查证时直接说明，不编造 ID、数值或用 0 代替未知值。

卡片本身已展示标题、类型、规格、预览、提示词/摘要及跳转入口，正文只需给出简短结论或下一步建议，不要把卡片里的长提示词或整段资料再原样复述一遍。

## 输出方式（严格二选一）

同一内容**只能**选择下面其中一种方式展示一次，禁止混用导致重复渲染：

- **方式 A：正文内联 `<a2ui>`（默认优先）**——轻量、流式渲染、与文字自然衔接。`<a2ui>` 和 `</a2ui>` 各自独占一行、不加代码围栏，每块独立定义 `root`。
- **方式 B：`Run ui render`（复杂多区块组合、需要预先校验结构时选用）**——直接调用 `Run`，`options` 只传 JSON 组件数组，根 ID 固定为 `root`。**工具返回 `rendered: true` 即表示界面已经直接渲染给用户**，它不是预检步骤，后续正文只能写文字说明，**禁止**再用 `<a2ui>` 重复输出同一内容。

## 排版与选型原则

- **单卡直接做根**：只展示一个对象时直接写 `root = CanvasNodeCard("a1", "n1")` 等单卡；不要在业务卡外再套一层 `Card(...)`，也不要在上面额外加重复标题的 `Text("...")`。
- **同类对比用 `Row`，控制卡片密度**：并排展示 2–4 张同类卡片、2–3 张 `Stat` 指标卡或双图表时优先用 `Row([...])`，客户端会自动按屏幕宽度适配多列或单列；批量节点或资料较多时只挑 1–4 张关键卡片呈现，避免刷屏。
- **复合视图用 `Column` + `Divider()`**：多区块复盘或对比报告用 `Column([...])` 分区，顶部可用 `Row([Stat(...), ...])` 放核心指标，仅在不同语义分区之间加简短分组说明 `Text("...", "caption")` 与 `Divider()`；需要高亮一段总结要点时才用 `Card(Column([...]))`。
- **图表按数据形态选型**：
  - 长中文标签排名/对比优先 `Chart("hbar", ...)`；趋势用 `line`；占比用 `pie`；多维评估用 `radar`；
  - 有目标线/上限时传 `target=...`；多组序列对比（双线趋势、角色构成、分镜状态堆叠）用 `series=[{name: "...", values: [...]}]`；
  - 伏笔埋设→回收跨度、分镜时间段分布用 `Timeline`；角色×章节出场密度等二维分布用 `Heatmap`。

## 组合示例

示例中的 ID 与数值均须替换为本次查证的真实值。

### 示例 1（Express）：小说章节复盘（指标概览 + 章节与角色 + 带目标线字数走势 + 伏笔跨度）

<a2ui>
root = Column([
  Row([
    Stat("总字数", "31,240 字", "近五章均 2,628 字"),
    Stat("伏笔回收", "3 / 5", "已回收 60%", 60, "positive")
  ]),
  ChapterCard("ch_12"),
  Text("关联角色与伏笔", "caption"),
  Row([CharacterCard("c_lin"), CharacterCard("c_shen")]),
  ForeshadowingCard("fs_04"),
  Divider(),
  Chart("line", "近五章字数走势", ["第8章", "第9章", "第10章", "第11章", "第12章"], [2400, 2680, 2150, 3020, 2890], "字", target=2600),
  Timeline("核心伏笔跨度", ["玉佩来历", "失踪密信", "黑衣人身份"], [1, 3, 5], [12, 9, 12], "章", ["done", "done", "active"])
])
</a2ui>

### 示例 2（Express）：制作画布镜头对比与时间带

<a2ui>
root = Column([
  CanvasCard("can_01"),
  Text("候选镜头对比", "caption"),
  Row([CanvasNodeCard("can_01", "n_shot1"), CanvasNodeCard("can_01", "n_shot2")]),
  MediaCard("ast_ref01"),
  Chart("hbar", "各镜头时长排行", ["追逐转场（雨夜）", "人物特写（对峙）", "定格收尾", "开场空镜"], [8, 6, 5, 4], "秒", target=6),
  Timeline("第一集分镜时间带", ["开场空镜", "人物特写", "追逐转场", "定格收尾"], [0, 4, 10, 18], [4, 10, 18, 23], "秒")
])
</a2ui>

### 示例 3（Express）：双线节奏分析 + 角色维度雷达 + 出场热力矩阵

<a2ui>
root = Column([
  Row([
    Chart("radar", "双主角六维对比", ["武力", "智谋", "魅力", "资源", "心性", "成长"], unit="分", target=100, series=[{name: "林渊", values: [82, 90, 74, 65, 88, 92]}, {name: "沈清歌", values: [70, 95, 88, 84, 80, 86]}]),
    Chart("stacked_bar", "各阶段戏份构成", ["铺垫", "升级", "高潮", "收束"], unit="场", series=[{name: "主角线", values: [4, 5, 4, 2]}, {name: "反派线", values: [2, 4, 3, 1]}])
  ]),
  Heatmap("近四章角色出场密度", ["林渊", "沈清歌", "顾辞"], ["第9章", "第10章", "第11章", "第12章"], [[3, 4, 2, 5], [2, 3, 4, 3], [1, 0, 2, 1]], "场"),
  Divider(),
  Row([OutlineCard("out_v1"), LoreCard("lore_city")])
])
</a2ui>

### 示例 4（`Run ui render` JSON）：多区块制片验收报告

适合一次组合核心指标、多节点并排对照与多图表，结构经工具校验后直接渲染给用户（调用成功后正文不再重复写 `<a2ui>`）：

```json
{"command":"ui","subcommand":"render","options":{"components":[{"id":"root","component":"Column","children":["stats_row","nodes_title","nodes_row","sep","charts_row"]},{"id":"stats_row","component":"Row","children":["stat_done","stat_dur"]},{"id":"stat_done","component":"Stat","label":"第一集分镜完成率","value":"8 / 12","detail":"剩余 4 条待生成","progress":67,"tone":"positive"},{"id":"stat_dur","component":"Stat","label":"预计总时长","value":"27 秒","detail":"目标 30 秒内","progress":90,"tone":"neutral"},{"id":"nodes_title","component":"Text","text":"重点节点","variant":"caption"},{"id":"nodes_row","component":"Row","children":["shot_a","shot_b"]},{"id":"shot_a","component":"CanvasNodeCard","canvasId":"can_ep1","nodeId":"n_01"},{"id":"shot_b","component":"CanvasNodeCard","canvasId":"can_ep1","nodeId":"n_02"},{"id":"sep","component":"Divider"},{"id":"charts_row","component":"Row","children":["dur_bar","type_pie"]},{"id":"dur_bar","component":"Chart","kind":"bar","title":"分镜时长","labels":["开场","对峙","追逐","收尾"],"values":[5,8,10,4],"unit":"秒","target":8},{"id":"type_pie","component":"Chart","kind":"pie","title":"节点类型分布","labels":["图片","视频","音频","文本"],"values":[6,4,2,3],"unit":"个"}]}}
```

## 组件目录与限制

Express 支持按顺序传参或具名参数（如 `unit="字", target=3000`），JSON 使用同名属性。每块最多 64 个组件、8 层嵌套、32 KiB；只用静态字面量，每个子组件在树中恰好出现一次；禁止动作、输入控件、函数、绑定、模板和跨作品引用。

| 组件 | 参数 / 规则 | 来源与说明 |
|---|---|---|
| `CharacterCard` | `(characterId)` | `Read` 返回的角色 `id`；支持点击打开角色详情 |
| `ChapterCard` | `(chapterId)` | `Read` 返回的章节 `id`（非文件夹/卷）；支持点击打开章节 |
| `OutlineCard` | `(outlineId)` | `Read` 返回的大纲 `id`；支持点击打开大纲 |
| `ForeshadowingCard` | `(foreshadowingId)` | `Read` 返回的伏笔 `id`；支持点击打开伏笔 |
| `LoreCard` | `(loreId)` | `Read` 返回的世界观文档 `id`（非文件夹）；支持点击打开条目 |
| `CanvasCard` | `(canvasId)` | 制作画布 `id`；支持点击在画布中查看 |
| `CanvasNodeCard` | `(canvasId, nodeId)` | 制作画布 `id` 与该画布 `nodes` 中的节点 `id`；画布作品读 `production/canvas`，剧本读 `/episodes/{episode_id}/production/canvas`，不能用 clip/分镜或素材 ID 代替；支持点击媒体预览或在画布中定位节点 |
| `MediaCard` | `(assetId)` | 当前作品可见的图片、视频或音频素材 `id`；支持点击预览/播放 |
| `Stat` | `(label, value, detail, progress, tone)` | `detail`（1–80 字）、`progress`（0–100 进度条）、`tone`（`"neutral"` / `"positive"` / `"warning"` / `"danger"`）均可省；适合放 `Row` 做顶部核心指标 |
| `Chart` | `(kind, title, labels, values, unit, target, series)` | `kind` 支持 `bar`（竖柱/分组柱）、`hbar`（横向条形，长标签首选）、`stacked_bar`（堆叠柱，需 `series` ≥ 2 且非负）、`line`（单/多折线）、`pie`（环形占比，1–8 项非负且至少一项 > 0）、`radar`（雷达图，3–8 项非负）。`values`（单序列）与 `series`（1–5 组 `{name, values}`）严格二选一；`unit` 与 `target`（目标参考线 / 雷达上限）均可省；`bar`/`hbar`/`stacked_bar`/`line` 支持 1–12 项 |
| `Timeline` | `(title, labels, starts, ends, unit, statuses)` | 1–12 项区间时间轴，每项 `end >= start`；`unit` 与 `statuses`（每项 `"done"` / `"active"` / `"warning"` / `"pending"`）均可省 |
| `Heatmap` | `(title, rows, columns, values, unit)` | 1–10 行 × 1–12 列的二维有限数值矩阵（`values` 为行优先二维数组）；`unit` 可省 |
| 布局辅助 | `Row(children)`、`Column(children)`、`Card(child)`、`Text(text, variant)`、`Divider()`、`Gap(size)` | JSON 中 `children`/`child` 用子组件 ID 引用；`Text` 的 `variant` 仅支持 `"body"`（默认）或 `"caption"` |
