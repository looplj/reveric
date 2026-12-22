---
name: 可视化展示
when_to_use: 用户想在作品对话里查看、对照或定位已有角色、章节、大纲、伏笔、世界观、制作画布、画布节点或媒体素材，或用统计图表比较数量、趋势、占比时使用。
description: 用可点击打开的只读业务卡片引用当前作品真实资料，或用柱状图、折线图、环形图呈现已核实的统计数据。
agent_scopes: [chat]
---

# 可视化展示

仅用于只读展示，不创建或修改作品。卡片必须引用当前作品内已核实的真实 ID，图表必须使用已核实的数值并写明统计范围与单位；缺少依据先查证，无法查证时直接说明，不编造 ID、数值或用 0 代替未知值。

卡片本身已展示标题、类型、规格、预览、提示词/摘要及跳转入口，正文只需给出简短结论或下一步建议，不要把卡片里的长提示词或整段资料再原样复述一遍。

## 输出方式（严格二选一）

同一内容**只能**选择下面其中一种方式展示一次，禁止混用导致重复渲染：

- **方式 A：正文内联 `<a2ui>`（默认优先）**——轻量、流式渲染、与文字自然衔接。`<a2ui>` 和 `</a2ui>` 各自独占一行、不加代码围栏，每块独立定义 `root`。
- **方式 B：`Run ui render`（复杂多区块组合、需要预先校验结构时选用）**——直接调用 `Run`，`options` 只传 JSON 组件数组，根 ID 固定为 `root`。**工具返回 `rendered: true` 即表示界面已经直接渲染给用户**，它不是预检步骤，后续正文只能写文字说明，**禁止**再用 `<a2ui>` 重复输出同一内容。

## 排版原则

- **单卡直接做根**：只展示一个对象时直接写 `root = CanvasNodeCard("a1", "n1")` 等单卡；不要在业务卡外再套一层 `Card(...)`，也不要在上面额外加重复标题的 `Text("...")`。
- **同类对比用 `Row`**：并排展示 2–4 张同类卡片或双图表时优先用 `Row([...])`，客户端会自动按屏幕宽度适配多列或单列。
- **复合视图用 `Column` + `Divider()`**：多区块复盘或对比报告用 `Column([...])` 分区，仅在不同语义分区之间加简短分组说明 `Text("...", "caption")` 与 `Divider()`；需要高亮一段总结要点时才用 `Card(Column([...]))`。

## 组合示例

示例中的 ID 与数值均须替换为本次查证的真实值。

### 示例 1（Express）：小说章节复盘（章节 + 角色并排 + 伏笔 + 字数趋势）

<a2ui>
root = Column([
  ChapterCard("ch_12"),
  Text("关联角色与伏笔", "caption"),
  Row([CharacterCard("c_lin"), CharacterCard("c_shen")]),
  ForeshadowingCard("fs_04"),
  Divider(),
  Chart("line", "近五章字数走势", ["第8章", "第9章", "第10章", "第11章", "第12章"], [2400, 2680, 2150, 3020, 2890], "字")
])
</a2ui>

### 示例 2（Express）：制作画布镜头对比与参考素材

<a2ui>
root = Column([
  CanvasCard("can_01"),
  Text("候选镜头对比", "caption"),
  Row([CanvasNodeCard("can_01", "n_shot1"), CanvasNodeCard("can_01", "n_shot2")]),
  MediaCard("ast_ref01"),
  Chart("bar", "各镜头时长对比", ["开场空镜", "人物特写", "追逐转场", "定格收尾"], [4, 6, 8, 5], "秒")
])
</a2ui>

### 示例 3（Express）：双图表节奏分析 + 大纲与世界观定位

<a2ui>
root = Column([
  Row([
    Chart("pie", "本卷戏份占比", ["主角线", "反派线", "支线群像"], [52, 31, 17], "%"),
    Chart("bar", "各阶段场次数", ["铺垫", "升级", "高潮", "收束"], [6, 9, 5, 3], "场")
  ]),
  Divider(),
  Row([OutlineCard("out_v1"), LoreCard("lore_city")])
])
</a2ui>

### 示例 4（`Run ui render` JSON）：多区块制片验收报告

适合一次组合总结卡、多节点并排对照与双图表，结构经工具校验后直接渲染给用户（调用成功后正文不再重复写 `<a2ui>`）：

```json
{"command":"ui","subcommand":"render","options":{"components":[{"id":"root","component":"Column","children":["summary","nodes_title","nodes_row","sep","charts_row"]},{"id":"summary","component":"Card","child":"summary_col"},{"id":"summary_col","component":"Column","children":["summary_h","summary_p"]},{"id":"summary_h","component":"Text","text":"第一集关键画面核对","variant":"body"},{"id":"summary_p","component":"Text","text":"以下两个镜头已配置提示词，点击卡片可预览成图或在画布中定位。","variant":"caption"},{"id":"nodes_title","component":"Text","text":"重点节点","variant":"caption"},{"id":"nodes_row","component":"Row","children":["shot_a","shot_b"]},{"id":"shot_a","component":"CanvasNodeCard","canvasId":"can_ep1","nodeId":"n_01"},{"id":"shot_b","component":"CanvasNodeCard","canvasId":"can_ep1","nodeId":"n_02"},{"id":"sep","component":"Divider"},{"id":"charts_row","component":"Row","children":["dur_bar","type_pie"]},{"id":"dur_bar","component":"Chart","kind":"bar","title":"分镜时长","labels":["开场","对峙","追逐","收尾"],"values":[5,8,10,4],"unit":"秒"},{"id":"type_pie","component":"Chart","kind":"pie","title":"节点类型分布","labels":["图片","视频","音频","文本"],"values":[6,4,2,3],"unit":"个"}]}}
```

## 组件目录与限制

Express 按以下顺序传参，JSON 使用同名属性。每块最多 64 个组件、8 层嵌套、32 KiB；只用字面量，每个子组件在树中恰好出现一次；禁止动作、输入控件、函数、绑定、模板和跨作品引用。

| 组件 | 参数 / 规则 | ID 来源与说明 |
|---|---|---|
| `CharacterCard` | `(characterId)` | `Read` 返回的角色 `id`；支持点击打开角色详情 |
| `ChapterCard` | `(chapterId)` | `Read` 返回的章节 `id`（非文件夹/卷）；支持点击打开章节 |
| `OutlineCard` | `(outlineId)` | `Read` 返回的大纲 `id`；支持点击打开大纲 |
| `ForeshadowingCard` | `(foreshadowingId)` | `Read` 返回的伏笔 `id`；支持点击打开伏笔 |
| `LoreCard` | `(loreId)` | `Read` 返回的世界观文档 `id`（非文件夹）；支持点击打开条目 |
| `CanvasCard` | `(canvasId)` | 制作画布 `id`；支持点击在画布中查看 |
| `CanvasNodeCard` | `(canvasId, nodeId)` | 制作画布 `id` 与该画布 `nodes` 中的节点 `id`；画布作品读 `production/canvas`，剧本读 `/episodes/{episode_id}/production/canvas`，不能用 clip/分镜或素材 ID 代替；支持点击媒体预览或在画布中定位节点 |
| `MediaCard` | `(assetId)` | 当前作品可见的图片、视频或音频素材 `id`；支持点击预览/播放 |
| `Chart` | `(kind, title, labels, values, unit)` | `unit` 可省；`bar`（数量对比）与 `line`（趋势）支持 1–12 项；`pie`（占比环形图）支持 1–8 项非负数且至少一项 > 0；`labels` 与 `values` 等长，数值为有限数字，标题/标签/单位各 1–80 字符 |
| 布局辅助 | `Row(children)`、`Column(children)`、`Card(child)`、`Text(text, variant)`、`Divider()`、`Gap(size)` | JSON 中 `children`/`child` 用子组件 ID 引用；`Text` 的 `variant` 仅支持 `"body"`（默认）或 `"caption"` |
