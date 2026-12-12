# 移动端短剧制作适配（Mobile Port）：自动横屏、桌面核共享与左侧 Side Sheet

> 本文是[短剧制作方案](README.md)的分篇，定义 Android 端「制片画布、3D 导演台、多轨剪辑与悬浮 AI 聊天」的 UI 对齐与架构复用方案。
> 平台范围：Android（横屏工作台）；所有共享层重构必须保持 Windows / macOS / Linux 桌面行为不变。
> 进度与状态在 [README 实施任务](README.md#实施任务)（MP-01 至 MP-11）同步维护。

[返回方案总览](README.md) · [画布作品](canvas-work.md) · [多轨剪辑](editing.md) · [桌面导演台](director.md)

---

## 1. 背景与现状

以下事实核对自 `bak/mobile` / `008f2830`（2026-11-23）：

### 已有基础

- **底层运行环境已打通 Android**：
  - `android/app/src/main/AndroidManifest.xml` 已声明 `android:configChanges="orientation|keyboardHidden|keyboard|screenSize|smallestScreenSize|..."` 且未锁死 `screenOrientation`，运行时切横屏不会重建 Activity、不会销毁 Flutter GPU / Impeller 3D 上下文或 FFmpeg 会话。
  - `lib/shared/services/production/runtime.dart` 与 `playback_service.dart` 已原生支持 Android（ExoPlayer + FFmpegKit）；`lib/shared/services/ai/` 的全部画布/制片/导演台/剪辑工具链已支持 `contentKindCanvas` 与剧本制片路径。
- **三个功能在当前分支已有初步移动端入口，但形态与桌面割裂**：
  - **制片画布**（`lib/mobile/features/production/canvas_*.dart`）：仅实现了最小节点图骨架（普通圆角卡 + 上下裸工具条），缺失桌面的毛玻璃浮层视觉、提示词查看/编辑与 AI 生成（Composer）、放大文本节点（`showProductionTextView`）、分镜拆格、全景/多视角、端口拖拽连线、撤销重做、资产库选择及悬浮 AI 聊天窗；剧本页「制作」Tab 内嵌在 `MobileWorkspaceHeader` + `MobileSectionChips` 之下，垂直空间紧张。
  - **3D 导演台**（`lib/mobile/features/director/page.dart`）：已复用共享 `DirectorWorkspace`，但 `workspace.dart` 的 `compact = maxWidth < 900` 断点与 `minHeight = 460` 导致手机横屏（~800×380dp）仍退化为 3-Tab 视图并产生外层滚动条，与 3D 视口手势冲突。
  - **剪辑**（`lib/mobile/features/editing/`）：为独立简陋实现，缺少桌面 `EditingRegion` 的实景预览（停帧抽取 + 走带条）、属性编辑（字幕、倍速、音量、不透明度、九宫格定位、淡入淡出）、素材库筛选与多轨缩放/拖边裁剪。

### 桌面核可复用性核查

对桌面 `lib/desktop/features/editing/`、`lib/desktop/features/production/`（95 文件）和 `lib/desktop/widgets/ai/chat/floating.dart` 的全量依赖核查结论：

1. **`FloatingAiChat`** 与 `productionChatProvider`：**0 桌面专属依赖**，可直接上移 `lib/shared/`。
2. **剪辑核心（`desktop/features/editing/`）**：已由 `EditingWorkspaceHost` 解耦，**无桌面原生插件依赖**，仅文件导入（`openFile`）与导出落盘（`getSaveLocation`）两处需宿主注入。
3. **制片画布核心（`desktop/features/production/`）**：95% 为纯 Flutter + `lib/shared/`，桌面耦合仅集中在 **5 处薄边界**：
   - `DesktopWindowFrame`（仅最外层 `canvas_work.dart` / `canvas_work_header.dart`）；
   - `super_drag_and_drop` / `super_clipboard`（仅 `drop_region.dart` 与 `region.dart` Ctrl+V 粘贴，移动端可跳过）；
   - `file_selector` 导入/保存（5 处调用点，可统一走平台文件适配层，Android 遵循 `.agents/rules/file-access.md` 清理 cache 副本 + 系统分享）；
   - 2 处桌面设置/模型选择弹窗（Composer 跳转 `ai_providers_page.dart`、`text_composer.dart` 的 `mode_model_selector.dart`）；
   - 手机横屏（~800×380dp）的浮层与触屏手势适配。

---

## 2. 目标与非目标

### 目标

1. **自动横屏与沉浸工作台**：进入独立画布、3D 导演台、剪辑或从剧本「制作」Tab 打开制片工作台时自动切换横屏并隐藏顶部状态栏（轻量沉浸）；工作台内部在画布 / 导演台 / 剪辑间切换零竖屏闪烁；退出工作台恢复系统默认方向。
2. **全功能对齐桌面**：3D 导演台、多轨剪辑、制片画布全部共享同一套核心实现，移动端完整获得提示词查看/编辑与 AI 生成、放大文本节点、实景剪辑预览与属性编辑、多轨时间线、毛玻璃悬浮画布 UI。
3. **横屏左右分治交互**：
   - **左侧 Side Sheet**：横屏下 `showMobileSheet` 自动切换为从左侧滑入的全高侧边 Sheet（标准档/宽档），统一承载菜单、对象/属性/素材面板、节点提示词 Composer、放大文本编辑器、风格库与导出表单；右侧保持露出主画布/3D 舞台/剪辑预览，便于实时观察结果且彻底避免被 380dp 高度和软键盘压扁。
   - **右侧跨页悬浮 AI 聊天**：复用桌面同款 `FloatingAiChat`（右下角 Agent 头像悬浮球 + 运行转圈 + 未读红点 + 审批胶囊 + 右侧悬浮窗），内嵌移动端聊天面板，在画布 / 导演台 / 剪辑间切换不断线。
4. **规则与平台安全边界**：
   - 桌面端（Windows / macOS / Linux）既有布局与交互零退化；
   - 文件导入/导出严格遵守 `.agents/rules/file-access.md`（Android 临时缓存副本清理 + 系统分享交付）；
   - 不改数据库 schema，不新增硬删除，不动既有业务数据。

### 非目标

1. 不将桌面 `DesktopWindowFrame`、原生文件拖放（`super_drag_and_drop`）和剪贴板 Ctrl+V 粘贴搬到移动端。
2. 不改动竖屏页面（首页、书架、小说/剧本正文编辑、设置）的导航壳与竖屏 `showModalBottomSheet` 行为。
3. 不改变桌面端既有三栏/悬浮 Composer 布局与快捷键体系。
4. 不在本次范围内新增移动端分镜列表视图、原文对照视图或桌面独占导出包格式。

---

## 3. 核心架构与交互设计

### 3.1 自动横屏栈（`LandscapeScope`）

```text
MobileLibraryPage (默认方向)
  └─ Navigator.push → MobileProductionWorkspacePage [LandscapeScope acquire: 0→1，锁横屏+轻量沉浸]
        ├─ ProductionCanvasRegion (画布)
        ├─ ScreenplayDirectorShell (3D 导演台，同壳切换，计数不变，零闪烁)
        ├─ EditingShell / CanvasEditingShell (剪辑，同壳切换，计数不变，零闪烁)
        └─ FloatingAiChat (最上层右侧悬浮球/窗，跨三视图保活)
  └─ Navigator.pop → [LandscapeScope release: 1→0，恢复系统默认方向+退出沉浸]
```

- 在 `SystemUiService` 维护引用计数（`_landscapeLocks`）：
  - `0 → 1`：仅在 Android（及 iOS）调用 `SystemChrome.setPreferredOrientations([landscapeLeft, landscapeRight])` + `enterFullscreen()`（隐藏状态栏，侧滑暂显）；
  - `> 1`：仅增减计数，不重复触发系统调用，避免路由嵌套（例如画布内独立 push 媒体预览页或单独打开 `MobileDirectorPage` / `MobileEditingPage`）退出子页时闪回竖屏；
  - `1 → 0`：恢复 `SystemChrome.setPreferredOrientations(const [])`（回归系统默认）+ `exitFullscreen()`。
- 左右两侧统一以 `SafeArea(left: true, right: true, top: false, bottom: false)` 避开挖孔摄像头与侧边手势区，支持顺/逆时针双方向横握。

### 3.2 `showMobileSheet` 横屏自动切换「左侧 Side Sheet」

扩展 `lib/mobile/widgets/sheet.dart`，保持调用方 API 统一（新增可选参数 `bool wide = false` 与 `double barrierOpacity`）：

| 屏幕形态 | 判定条件 | 呈现形式 | 尺寸规则 | 关闭方式 |
|---|---|---|---|---|
| 竖屏 / 大屏竖向 | 默认 | 现有 `showModalBottomSheet`（顶部圆角 + drag handle） | 最大高 `0.78 * H`，保持现状零回归 | 下滑 / 点遮罩 / 返回键 |
| 手机横屏矮视口 | `width > height && height < 520` | **左侧滑入 Side Sheet**（`showGeneralDialog` + `SlideTransition`，全高，右侧圆角 `RevericRadius.card` + 投影） | 标准档：`min(380, W * 0.48)`；宽档（`wide: true`）：`min(560, W * 0.70)` | 点右侧极浅遮罩 / 左滑手势 / 返回键 |

- **安全区与键盘**：`SafeArea(left: true, top: true, bottom: true, right: false)` 避开左侧挖孔；外层包裹 `AnimatedPadding(padding: EdgeInsets.only(bottom: media.viewInsets.bottom))`，确保横屏弹键盘时内部 `MobileSheetScaffold` 滚动区与 footer 始终可见可点。
- **使用分工**：
  - 标准档：菜单（`+` 添加、节点长按菜单）、导演台对象/角色/道具/机位/运镜/属性面板、剪辑素材/属性面板；
  - 宽档（`wide: true`）：制片画布提示词与生成 Composer、放大文本节点（`RevericMarkdownEditor`）、风格库、剪辑/导演台导出表单与进度。

### 3.3 三个工作台的横屏布局契约

| 工作台 | 主画面（满幅） | 左侧 Side Sheet 承载 | 右侧悬浮层 |
|---|---|---|---|
| **3D 导演台** | 单行紧凑 `DirectorHeader` + 满幅 3D 舞台（无外层 460dp 强滚动）+ 底部可展开紧凑时间轴（展开上限 ~35% 高）+ 左侧 56dp 分类 Rail | 点分类 Rail（对象/角色/道具/机位/运镜）或顶栏「属性」按钮 → 滑出对应侧栏或 `Inspector`，右边 3D 舞台实时可见 | 跨页 `FloatingAiChat`（画布壳进入时） |
| **多轨剪辑** | 单行紧凑顶栏 + 实景预览与走带条（~45% 高）+ 多轨时间线（~55% 高，轨道头窄化至 ~96dp，触屏放大裁剪手柄命中区） | 顶栏/工具栏点击「素材」「属性」「导出」→ 滑出共享 `EditingAssets`（无 hover 常显按钮）/ `EditingInspector` / 导出表单（Android 完成后走系统分享） | 跨页 `FloatingAiChat`（画布壳进入时） |
| **制片画布** | 全屏点阵无限画布 + 左上返回/标题毛玻璃胶囊 + 左下 `CanvasFloatingCluster`（适应/缩放/整理/撤销/重做/资产/导入）+ 底部居中圆形 `+` 添加键 + 外置标题节点卡 + 选中节点 `NodeBar` | 点 `NodeBar`「提示词/生成」→ 宽档 Side Sheet 承载 `ProductionComposer` / `ImageComposer` / `AudioComposer`；点「放大」/双击文本 → 宽档 Side Sheet 承载 `RevericMarkdownEditor`；`+` 菜单、节点长按菜单、资产库、风格库、规格/模型选择均走左侧 Side Sheet | 常驻 `FloatingAiChat`（右下角 Agent 悬浮球 + 展开贴右浮层 `min(420, W * 0.52)`，弹键盘顶起并让出球位） |

### 3.4 剧本页「制作」Tab 入口策略

- `MobileScreenplayEditorPage` 停留在竖屏，避免滑动切 section 时突然强制横屏及顶栏/chips 占高冲突。
- `ScreenplayWorkspaceSection.video` 渲染竖屏入口页（展示当前集制作概览与「进入制片画布」主按钮），点击后 `Navigator.push` 打开 `MobileProductionWorkspacePage.episode(...)` 进入完整横屏工作台（与独立画布共用同一工作台壳）。

### 3.5 设计系统与跨平台约束

- 落地阶段同步更新 `.agents/rules/design-system.md`：明确「横屏创作工作台（制片画布 / 3D 导演台 / 剪辑）」为移动端专项规则——保留 `Navigator.push` 全屏路由，工作台内使用横屏自动切换的**左侧 Side Sheet**、画布毛玻璃浮层与右侧 `FloatingAiChat`。
- 严禁 `lib/mobile/` 反向 import `lib/desktop/`；所有共享 UI 统一迁至 `lib/shared/widgets/`（`canvas/`、`editing/`、`production/`、`ai/chat/`）。

---

## 4. 实施任务图（Task Graph）

每个 Task 对应**一次独立可编译、可通过测试、可单独提交与回滚的 Git Commit**。不含跨 commit 才可编译的半成品状态。

### 4.1 依赖关系图（DAG）

```text
  [MP-01] LandscapeScope 底座        [MP-02] showMobileSheet 左侧 Side Sheet
  (可并行)                           (可并行)
      │                                  │
      ├──────────────┬───────────────────┼──────────┬──────────────────┐
      │              │                   │          │                  │
      │              ▼                   │          │                  │
      │    [MP-03] 3D 导演台横屏对齐 ◄────┘          │                  │
      │              │                              │                  │
      │              │    [MP-04] 剪辑核心上移 shared │                  │
      │              │    & Host 平台接缝 (可并行)    │                  │
      │              │               │              │                  │
      │              │               ├──────────────┼────────────┐     │
      │              │               ▼              │            │     │
      │              │    [MP-05] 剪辑横屏触屏适配 ◄─┘            │     │
      │              │    & MobileEditingPage 切换               │     │
      │              │               │                           ▼     │
      │              │               │              [MP-06] 画布原语上移│
      │              │               │              & 制片平台适配接口  │
      │              │               │                           │     │
      │              │               │                           ▼     │
      │              │               │              [MP-07] 制片画布上移│
      │              │               │              & 横屏 Sheet 适配   │
      │              │               │                           │     │
      │              │    [MP-08] FloatingAiChat 上移            │     │
      │              │    & MobileNovelChat 嵌入态 (可并行)       │     │
      │              │               │                           │     │
      ▼              ▼               ▼                           ▼     │
      └──────────────┴───────────────┴──────────┬────────────────┴─────┘
                                                ▼
                                 [MP-09] 移动统一横屏创作壳
                                 (画布/导演/剪辑 + 右侧悬浮聊)
                                                │
                                 ┌──────────────┴──────────────┐
                                 ▼                             ▼
                   [MP-10] 剧本制作入口整合        [MP-11] 规则同步与
                   & 旧移动画布骨架清理             全量回归 / 真机验收
```

> **并行度**：`MP-01`、`MP-02`、`MP-04`、`MP-08` 四条线零互相依赖，可并行推进或按编号顺序逐一提交。

### 4.2 逐任务实施与提交合同

| ID | 任务与建议 Commit 主题 | 依赖 | 主要改动文件 | 完成标准与独立验证 |
|---|---|---|---|---|
| **MP-01** | **横屏引用计数底座与 `LandscapeScope`**<br>`feat(mobile): add reference-counted LandscapeScope for landscape workspaces` | 无 | `lib/shared/services/system_ui_service.dart`<br>NEW `lib/shared/components/landscape_scope.dart`<br>NEW `test/shared/components/landscape_scope_test.dart` | `SystemUiService` 增加 `acquireLandscape()` / `releaseLandscape()` 引用计数；仅在移动平台调用 `SystemChrome.setPreferredOrientations` 与轻量沉浸；嵌套挂载两个 `LandscapeScope` 销毁内层时不恢复方向，全部销毁才恢复默认。验证：`fvm flutter analyze` + `landscape_scope_test.dart`。 |
| **MP-02** | **`showMobileSheet` 横屏左侧 Side Sheet 适配**<br>`feat(mobile): adapt showMobileSheet to left side sheet in landscape` | 无 | `lib/mobile/widgets/sheet.dart`<br>NEW `test/mobile/widgets/sheet_test.dart` | 新增可选 `wide: false`、`barrierOpacity` 参数；竖屏分支保持原 `showModalBottomSheet` 零变化；横屏矮视口（`W > H && H < 520`）自动以左侧滑入 Side Sheet 展示（标准档 `min(380, W*0.48)`、宽档 `min(560, W*0.70)`，全高、右侧圆角、点遮罩/左滑/返回关闭、避挖孔 `SafeArea`、键盘 `viewInsets` 顶起）。验证：`sheet_test.dart` 覆盖竖屏 `390×844` 与横屏 `800×380`（含标准档、宽档与键盘 inset）。 |
| **MP-03** | **3D 导演台横屏满幅布局与左侧 Side Sheet 面板**<br>`feat(director): adapt workspace to landscape full-stage with left side sheets` | MP-01、MP-02 | `lib/shared/widgets/director/workspace.dart`<br>`lib/shared/widgets/director/header.dart`<br>`lib/shared/widgets/director/stage.dart`<br>`lib/shared/widgets/director/timeline_bar.dart`<br>`lib/mobile/features/director/page.dart`<br>`test/desktop/director/layout_test.dart`<br>NEW `test/mobile/features/director/landscape_layout_test.dart` | `DirectorWorkspace` 区分三档：`>= 960` 桌面三栏不变；横屏矮宽（`600–959` 且移动/注入侧边面板呈现器时）保留单行 `DirectorHeader`、满幅 3D 舞台（移除 460dp 强外层滚动）、左侧 56dp 分类 Rail + 顶栏「属性」按钮，点击通过左侧 Side Sheet 展示对应面板/Inspector；`< 600` 保持 3-Tab。`MobileDirectorPage` 包裹 `LandscapeScope` 并注入 `showMobileSheet`。验证：`test/desktop/director/` 回归 + 新增 `800×380` 无溢出与面板打开测试。 |
| **MP-04** | **剪辑核心上移 `shared` 并扩展宿主平台接缝**<br>`refactor(editing): move editing core to shared and add platform host hooks` | 无 | MOVE `lib/desktop/features/editing/{region,preview,timeline,clip,inspector,assets,export_dialog,controller,host,support,shell,canvas_shell}.dart` → `lib/shared/widgets/editing/`（桌面处保留或更新全部 import）<br>`lib/desktop/features/editing/` 桌面宿主封装<br>同步受影响桌面引用与测试 | 在 `EditingWorkspaceHost` 新增 `pickImportMedia()`、`deliverExport(file, name, srt)` 与可选侧栏/导出呈现器；桌面 `WorkEditingHost` 与 `GalleryEditingHost` 实现原逻辑，桌面 UI 与行为逐字不变。验证：`fvm flutter analyze` + `test/desktop/features/editing/` 与 `test/desktop/features/production/` 相关测试全绿。 |
| **MP-05** | **共享剪辑横屏触屏适配与 `MobileEditingPage` 切换**<br>`feat(editing): share desktop editing workspace on Android in landscape` | MP-01、MP-02、MP-04 | `lib/shared/widgets/editing/{region,preview,timeline,clip,assets,export_dialog}.dart`<br>`lib/mobile/features/editing/page.dart`<br>NEW `lib/mobile/features/editing/host.dart`<br>DELETE 旧冗余 `lib/mobile/features/editing/{timeline,assets,trim_sheet,playback}.dart`（核对无外部引用后移除）<br>NEW `test/mobile/features/editing/landscape_editing_test.dart` | 矮视口（`< 500dp`）预览/时间线动态配比（约 45%/55%，取消 460dp 下限）、窄轨道头（~96dp）、触屏下 `EditingAssets` 操作按钮常显不依赖 hover、裁剪手柄加宽热区；窄宽时隐藏固定右栏，顶栏/工具栏通过左侧 Side Sheet 打开「素材」「属性」与宽档「导出」。`MobileEditingPage` 接入 `LandscapeScope` + `MobileEditingHost`（复用 `importMobileProductionMedia` 清理 cache 副本与 `shareMobileProductionMedia`）。验证：桌面 editing 回归 + 移动 `800×380` 无溢出与导入/导出宿主单测。 |
| **MP-06** | **画布视觉原语上移 `shared` 与制片平台适配层**<br>`refactor(production): share canvas glass primitives and add production platform adapter` | MP-02 | MOVE `lib/desktop/features/canvas/widgets/{glass,floating_cluster,zoom_control}.dart` → `lib/shared/widgets/canvas/`<br>共享化 `media_preview.dart`（含 `playback_controls.dart`、`library_menu_item.dart`）或抽媒体预览入口<br>NEW `lib/shared/widgets/production/platform_adapter.dart`<br>更新桌面 `canvas/`、`production/` 引用 | 定义 `ProductionPlatformAdapter`（InheritedWidget 或宿主对象），收口 5 处平台差异：① 文件单/多选导入（含缓存清理）、② 文件保存/系统分享、③ 打开 AI 供应商设置页、④ 文本节点模型选择、⑤ 弹层/菜单承载（桌面 popover/dialog vs 移动左侧 Side Sheet）及是否启用原生拖放/剪贴板。桌面端挂默认桌面 adapter，行为零变更。验证：`fvm flutter analyze` + 桌面 `canvas/` & `production/` 测试全绿。 |
| **MP-07** | **制片画布核心上移 `shared` 与横屏触屏 / Side Sheet 适配**<br>`feat(production): share desktop production canvas core with touch and side-sheet adapters` | MP-04、MP-06 | MOVE `lib/desktop/features/production/` 核心（除桌面窗口壳 `canvas_work.dart`、`canvas_work_header.dart` 外）→ `lib/shared/widgets/production/`<br>更新 `drop_region.dart`、`board.dart`、`region.dart`、`node_bar.dart`、`text_view.dart`、`composer.dart`、`image_composer.dart`、`audio_composer.dart`、`text_composer.dart`、`canvas_controls.dart`、`upload.dart`、`asset_picker.dart`、`scene_recognition.dart`、`canvas_package_file.dart`<br>更新桌面引用与测试 | ① 移动端自动跳过 `DropRegion` 与 Ctrl+V 剪贴板；② 触屏 `marqueeSelectionOnDrag: false`（单指拖画布/拖节点、双指缩放），长按节点触发节点菜单；③ 矮视口下选中生成节点不在节点正下方强锚定巨型 Composer，而是在 `NodeBar` 提供「提示词/生成」按钮以**宽档左侧 Side Sheet** 承载完整 Composer；④ 放大文本节点（`showProductionTextView`）、`+` 添加菜单、资产库、风格库、规格/模型选择在移动端走左侧 Side Sheet。验证：`fvm flutter analyze` + 桌面全量 production/canvas_work/undo 测试全绿 + 新增移动触屏/矮屏 widget 测试。 |
| **MP-08** | **`FloatingAiChat` 上移 `shared` 与 `MobileNovelChatPage` 内嵌面板模式**<br>`feat(ai): share FloatingAiChat shell and add embedded mobile chat panel` | 无 | MOVE `lib/desktop/widgets/ai/chat/floating.dart` → `lib/shared/widgets/ai/chat/floating.dart`<br>`lib/mobile/pages/novel_chat_page.dart`（抽 `MobileNovelChatPanel` 或 `embedded` 参数）<br>更新桌面 `canvas_work.dart`、`novel_editor.dart`、`canvas_gallery` 引用<br>NEW `test/shared/widgets/ai/floating_chat_test.dart` | `FloatingAiChat` 增加横屏软键盘 `viewInsets.bottom` 顶起、键盘弹起时临时让出底部悬浮球高度与紧凑宽 `min(420, W * 0.52)`；`MobileNovelChatPanel` 去掉外层 `PopScope` 与全屏返回栏，提供紧凑顶栏（历史/新建/权限/收起）并保留全部聊天、工具审批与 Todo 能力。验证：桌面悬浮聊测试 + `floating_chat_test.dart` 横屏展开/收起/键盘避让测试。 |
| **MP-09** | **移动端统一横屏创作壳（画布 / 导演台 / 剪辑 + 右侧跨页悬浮聊）**<br>`feat(mobile): add unified landscape production workspace with floating AI chat` | MP-01、MP-03、MP-05、MP-07、MP-08 | NEW `lib/mobile/features/production/workspace_page.dart`（含 `MobileProductionPlatformAdapter`）<br>`lib/mobile/features/production/canvas_page.dart`<br>`lib/mobile/pages/workspace_editor_page.dart`<br>NEW `test/mobile/features/production/workspace_page_test.dart` | 对标桌面 `CanvasWorkPage`：外层 `LandscapeScope` + `SafeArea(top: false, bottom: false)`，内部组合 `ProductionHistoryRegion` + `ScreenplayDirectorShell` + `CanvasEditingShell`/`EditingShell` + `ProductionCanvasRegion`（支持独立画布 `episodeId: ''` 与剧本集 `episodeId` 两种构造），顶层挂载共享 `FloatingAiChat`（内嵌 `MobileNovelChatPanel`，跨画布/导演台/剪辑不断线），注入 `MobileProductionPlatformAdapter` 与 `MobileEditingHost` / `MobileDirectorExport`。独立画布入口切至新工作台。验证：`workspace_page_test.dart` 覆盖画布→导演台→剪辑切换、悬浮聊保活、提示词与放大文本左侧 Side Sheet 打开。 |
| **MP-10** | **剧本页「制作」Tab 竖屏入口改造与旧移动画布清理**<br>`refactor(mobile): open screenplay production in full-screen landscape workspace` | MP-09 | `lib/mobile/features/screenplay/editor_page.dart`<br>NEW `lib/mobile/features/screenplay/production_entry.dart`<br>DELETE 旧 `lib/mobile/features/production/canvas_{region,node,actions}.dart`（核对无引用后清理）<br>`test/mobile/features/screenplay/editor_page_test.dart` | 剧本页 `ScreenplayWorkspaceSection.video` 改为竖屏入口页，展示当前集制作状态与「进入制片画布」按钮，点击 `Navigator.push` 打开 `MobileProductionWorkspacePage.episode(...)` 自动横屏；清理已被共享核替代的旧移动画布骨架代码。验证：`editor_page_test.dart` 与 `test/mobile/pages/library_content_kind_test.dart` 全绿。 |
| **MP-11** | **设计系统规则同步、全量回归与 Android 真机验收**<br>`docs(design): document mobile landscape creative workspace and verify Android build` | MP-10 | `.agents/rules/design-system.md`<br>`docs/solutions/short-drama/README.md` | 在 `design-system.md` 登记横屏创作工作台的左侧 Side Sheet、画布毛玻璃与右侧悬浮 AI 聊天规则；运行受影响全目录 `fvm flutter analyze` + 串行 `fvm flutter test` + Android Debug/Release 构建；在 Android 真机/模拟器完成完整验收清单并在 README 任务表回写实际验证记录。 |

---

## 5. 关键风险与缓解

| 风险 | 触发条件 | 应对措施 |
|---|---|---|
| 小屏横屏 + 系统大字体导致剪辑溢出 | 约 `640×320dp` 且 `textScaler > 1.2` | 剪辑顶栏、走带条与时间线工具栏均支持窄宽收成纯图标，预览与时间线按可用高度弹性分配，不设大于视口的固定最小高度；MP-05 专项加 `640×320` 溢出测试 |
| 横屏下左侧 Side Sheet 弹键盘遮挡输入框 | 在提示词 Composer 或放大文本编辑中调起输入法 | `showMobileSheet` 横屏态外层按 `viewInsets.bottom` 顶起，`MobileSheetScaffold` 中间 `Flexible` 内部可滚，header 采用紧凑高度 |
| 移动 `build_runner` 生成文件或桌面测试 import 漂移 | MP-04 / MP-07 批量移动文件 | 严守 `AGENTS.md` 移动带 `.g.dart` 文件规则（如有先删旧 `.g.dart` 再 codegen）；每个搬运任务独立提交并立刻跑桌面全量受影响目录测试 |
| Android 文件选择器临时副本泄漏 | 多处导入入口未走清理逻辑 | 全部 Android 单/多文件导入强制经由 `ProductionPlatformAdapter` / `MobileEditingHost` 统一调用 `importMobileProductionMedia`（`finally` 删除 cache 副本），导出走临时文件 + `shareMobileProductionMedia` |

---

## 6. 验收清单

### 自动化验证（每任务提交前）

- 改动范围 `fvm flutter analyze` 0 issue；
- 受影响测试目录串行执行 `fvm flutter test`（含桌面既有回归与新增移动 `800×380` / `640×320` 布局测试）；
- MP-11 完成前执行 Android 构建校验（`fvm flutter build apk --debug` / `--release`）。

### Android 真机 / 模拟器手工验收（MP-11）

1. **方向生命周期**：书架（竖屏）→ 独立画布（自动横屏、状态栏隐藏）→ 打开 3D 导演台 → 返回画布 → 打开剪辑 → 返回画布 → 返回书架（恢复默认方向、状态栏恢复），全程无竖屏闪烁；顺/逆时针翻转均避开挖孔屏。
2. **制片画布**：毛玻璃胶囊、缩放/适应/整理/撤销重做、节点外置标题、选中节点打开宽档左侧 Side Sheet 编辑提示词并提交生成、放大编辑文本节点关闭自动保存、添加节点与连线、从系统相册导入媒体（确认 cache 清理）。
3. **3D 导演台**：满幅 3D 视口手势流畅无外层滚动冲突、点左侧 Rail/属性滑出左侧 Side Sheet 且右侧 3D 舞台实时联动、时间轴展开收起正常、导出 PNG/MP4 分享成功。
4. **多轨剪辑**：实景停帧与连续播放预览正常、多轨时间线缩放/分割/裁剪/撤销重做流畅、左侧 Side Sheet 选素材插入与调字幕/倍速/音量生效、导出 MP4 调起系统分享。
5. **跨页悬浮 AI 聊天**：画布打开右下角悬浮球发起对话 → 后台执行中收起看运行转圈与进度胶囊 → 切进 3D 导演台与剪辑悬浮球不中断 → 展开审批与软键盘输入不遮挡。
6. **剧本入口**：剧本页「制作」Tab 保持竖屏，点击入口进入同一横屏制片工作台，返回后剧本页状态正常。
