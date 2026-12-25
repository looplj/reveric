# Flutter 框架缺陷与规避措施

- 每个条目记录受影响的平台、触发条件、上游 issue、规避方式和代码位置。多个位置采用同一方案时，归入同一条目。
- 在每处规避代码旁写明对应的 issue URL 和 `.agents/rules/flutter-workarounds.md` 路径。集中封装的规避措施在封装处标注即可。
- 复核时，以项目锁定的 Flutter SDK 和原复现步骤为准。确认当前 SDK 已包含上游修复，并验证移除规避措施后原问题无法复现，再同步清理代码注释和本文件条目。

## Flutter #196761：macOS 更新可选文本时崩溃

- **问题。** 开启 macOS 无障碍语义时，更新 `SelectableText` 的内容可能触发 `-[AXPlatformNodeCocoa startEditing]: unrecognized selector`，导致应用退出。MCP 页切换客户端会更新同一个配置预览。
- **上游。** [问题 #196761](https://github.com/flutter/flutter/issues/196761) · [引擎修复 PR #196583](https://github.com/flutter/flutter/pull/196583)
- **规避。** 用 `SelectionArea(child: Text(...))` 展示会变化的只读文本。普通文本保留选择和朗读能力，避免进入引擎的文本输入框更新路径。
- **位置。** [MCP 客户端配置的连接地址和配置预览](../../lib/shared/widgets/settings/mcp/client_configuration.dart)
- **复核。** 在 macOS 开启无障碍语义，反复切换客户端配置和通用 JSON，检查预览和复制内容。[配置区回归测试](../../test/shared/widgets/settings/mcp/server_section_test.dart)覆盖文本语义和复制。

## Flutter #111821：清除选区时集合发生变化

- **问题。** 选区清除时，Flutter 可能在遍历过程中遇到选区元素增删。上游记录的是 Web 上的 `ConcurrentModificationError`，供排查 Reveric 流式文本的选区问题时参考。
- **上游。** [相关问题 #111821](https://github.com/flutter/flutter/issues/111821)
- **规避。** 流式内容增长期间通过 `StableSelectionArea(selectable: false)` 禁止注册选区，内容稳定后恢复选择。
- **位置。** [StableSelectionArea](../../lib/shared/widgets/stable_selection_area.dart)
- **复核。** 在流式回复中执行选区相关操作，检查内容增长期间及结束后的选择行为。[选区回归测试](../../test/shared/widgets/stable_selection_area_test.dart)

## Flutter #13238：iOS 解除横屏锁后界面不跟随设备方向

- **问题。** 画布等横屏工作台退出时，`SystemChrome.setPreferredOrientations([])` 在 iOS 16+ 会把方向掩码恢复成全部允许，再调用 `requestGeometryUpdate`。新掩码仍包含当前横屏，系统不旋转。手机已经竖过来时，作品列表会停在横屏布局里。
- **上游。** [问题 #13238](https://github.com/flutter/flutter/issues/13238)。引擎在 `FlutterViewController.performOrientationUpdate` 里按整份掩码请求几何更新，锁定的 Flutter SDK（`.fvmrc`）仍是这个实现。
- **规避。** 偏好恢复之后，iOS 再通过 `reveric/system_ui` 的 `snapToDeviceOrientation` 按 `UIDevice` 方向请求一次单一方向的几何更新。iPhone 不支持倒置竖屏，读到倒置时回落到正竖屏。Android 的 `SCREEN_ORIENTATION_UNSPECIFIED` 会按传感器回正，不走这条路径。
- **位置。** [SystemUiService](../../lib/shared/services/system_ui_service.dart)、[AppDelegate](../../ios/Runner/AppDelegate.swift)
- **复核。** iPhone 竖持打开画布再返回，作品列表应转回竖屏；手机仍横持时保持横屏，转回竖持后跟随。模拟器需完整重启才能加载原生通道。[横屏锁测试](../../test/shared/components/landscape_scope_test.dart)确认 iOS 在清空方向偏好之后才请求这次对齐，Android 和 macOS 不请求。

## Flutter #103811 / #105014：Windows 下 CJK 回退字体飘移与 `w600` 按钮命中第三方字体

- **问题。** Windows 默认 `Segoe UI` 无中文字形，微软雅黑仅提供 `w300` / `w400` / `w700` 字重；当按钮主题（`FilledButton`、`OutlinedButton` 等）或局部 `DefaultTextStyle` 传入 `fontFamily == null` 且字重为 `w500` / `w600` 的 `TextStyle` 时，会覆盖外层 `DefaultTextStyle`，使 Skia/DirectWrite 在用户本机全部字体中自由回退，出现异体字、字重不均，甚至命中第三方「简转繁」字体把简体文案渲染成繁体。
- **上游。** [问题 #103811](https://github.com/flutter/flutter/issues/103811) · [问题 #105014](https://github.com/flutter/flutter/issues/105014)
- **规避。** Windows 桌面端在 `RevericTypography.desktopWindows`、`RevericThemeData.toThemeData()` 及 `RevericTheme.typographyOf()` 中统一为标题与 UI 文本（含 5 个按钮主题）固定 `fontFamily: 'Segoe UI'` 和 `fontFamilyFallback: ['Microsoft YaHei UI', 'Microsoft YaHei']`；同时所有平台的按钮主题都从平台默认字体或显式 `fontFamily` 继承字体族，不再传入裸 `fontFamily: null`。
- **位置。** [RevericTypography](../../lib/shared/theme/reveric_typography.dart)、[RevericThemeData](../../lib/shared/theme/reveric_theme.dart)
- **复核。** 在安装第三方繁化字体（如经典繁系列）的 Windows 环境下检查首页按钮（导入 TXT、蒸馏小说、新建小说、快速开书、继续写作）及分段控件、弹窗按钮是否全部按微软雅黑简体渲染。[主题回归测试](../../test/shared/theme/reveric_theme_test.dart)覆盖 Windows 字体回退链与按钮主题解析。

## Flutter #194199：macOS 开启无障碍语义时 IME 首键中断、`Build scheduled during frame` 与 `clearClient` 残留 `_client`

- **问题。** 开启 macOS 无障碍语义（任一 AX 客户端访问窗口即可触发，如 VoiceOver、Raycast、窗口管理工具、`cua-driver`）后，锁定引擎存在两处联动缺陷：
  1. `AccessibilityBridgeMac` 忽略 `FOCUS_CHANGED`，直到首个按键触发 `VALUE_CHANGED` / `DOCUMENT_SELECTION_CHANGED` 才在 `FlutterView.updateSemantics` 帧内同步调用 `-[FlutterTextField startEditing]` → `[self selectText:self]`。AppKit 随即回调 `-[FlutterTextInputPlugin unmarkText]`，强行提交正在组词的拼音（如首字母 `f`）并中断 IME 候选框；同步重入 Dart 的 `EditableTextState.updateEditingValue` 在 Debug 下抛出 `Build scheduled during frame.` 且跳过 `ensureVisualUpdate()` 导致画面停住。
  2. `-[FlutterTextInputPlugin resignAndRemoveFromSuperview]`（由 `hide` / `clearClient` 调用）把插件从视图树摘除，却未清空弱引用 `_client`。下次 `show` 见 `_client != nil` 跳过 `addSubview`，对 `nil` 窗口执行 `makeFirstResponder:` 静默失败却仍置 `_shown = TRUE`，输入框彻底无法输入。
- **上游。** [问题 #194199](https://github.com/flutter/flutter/issues/194199) · [已未合并关闭的 PR #194220](https://github.com/flutter/flutter/pull/194220)
- **规避。**
  1. 原生层在 [MainFlutterWindow.installTextInputSemanticsWorkaround](../../macos/Runner/MainFlutterWindow.swift) 为 `FlutterTextField` 与 `FlutterTextInputPlugin` 补防：
     - VoiceOver 未开启（`!NSWorkspace.shared.isVoiceOverEnabled`）时直接跳过 `FlutterTextField.startEditing`，让 `FlutterTextInputPlugin` 保持直接挂在 `FlutterViewController.view` 下（不借调为 `NSTextField` field editor，彻底避免 `selectText:` 引发 `resignFirstResponder`/`unmarkText` 及 `FlutterTextField` 卸载带走 `firstResponder`）。
     - VoiceOver 开启时，在离窗或 `fieldEditor.hasMarkedText()` 时跳过 `startEditing`，其余情况推迟到下一轮主队列且校验 `window.firstResponder === editor` 后再执行；并在 `FlutterTextField.removeFromSuperview` 前把仍活跃的 `editor` 救回父视图并恢复 `firstResponder`。
     - 在 `FlutterTextInputPlugin.resignAndRemoveFromSuperview` 收尾将弱引用 `client` 置为 `nil`。
  2. Dart 层在 [useTextInputConnectionRecovery](../../lib/shared/hooks/use_text_input_recovery.dart) 限定仅 macOS 生效且 `SemanticsBinding.instance.semanticsEnabled` 为 `true` 时跳过主动 `unfocus`/`requestFocus`；在 [AiChatPanel](../../lib/desktop/widgets/ai/chat/panel.dart) 加载 `runtimeState` 期间保持 `ChatComposer` 挂载；在 [ChatComposer](../../lib/desktop/widgets/ai/chat/composer.dart) 与 [HomeStartComposer](../../lib/shared/widgets/home/start_composer.dart) 合成期跳过发送按钮和 slash 建议重建，且外层按键监听 `Focus` 设为 `canRequestFocus: false, skipTraversal: true`。
- **位置。** [MainFlutterWindow](../../macos/Runner/MainFlutterWindow.swift)、[useTextInputConnectionRecovery](../../lib/shared/hooks/use_text_input_recovery.dart)、[AiChatPanel](../../lib/desktop/widgets/ai/chat/panel.dart)、[ChatComposer](../../lib/desktop/widgets/ai/chat/composer.dart)、[HomeStartComposer](../../lib/shared/widgets/home/start_composer.dart)
- **复核。** 在 macOS 开启无障碍语义，使用中文输入法在首页输入框、聊天框、章节编辑器反复打字、切换窗口并切回，确认首键不再提前上屏、无 `Build scheduled during frame.` 日志且切换窗口/会话后仍可正常输入。[macOS RunnerTests](../../macos/RunnerTests/RunnerTests.swift)、[use_text_input_recovery_test.dart](../../test/shared/hooks/use_text_input_recovery_test.dart) 与 [composer_test.dart](../../test/desktop/widgets/ai/chat/composer_test.dart) 覆盖两层规避边界。

## Dart SDK #64944：Release TFA 读取 record 的 `.canvas` 时崩溃

- **问题。** 锁定的 Dart `3.15.0-177.0.dev` 在 AOT/TFA 中，若推断出的 record 形状与静态类型不一致，读取名为 `canvas` 的字段会把 `canvas`.substring(1) 得到的 `anvas` 交给 `int.parse`，Release 编译失败。Debug 不跑这条 TFA 路径。
- **上游。** [问题 #64944](https://github.com/dart-lang/sdk/issues/64944) · 修复提交 [0e14de1](https://github.com/dart-lang/sdk/commit/0e14de1362d10cf8a34bf95df067ec6d5cf0ba7e)。当前 `.fvmrc` 锁定的 Flutter SDK 不含该修复。
- **规避。** 把作为 Riverpod family 参数、并读取 `.canvas` 的 `PreviewTarget` 做成带 `==` / `hashCode` 的 class。
- **位置。** [PreviewTarget](../../lib/shared/services/remote_access/previews.dart)
- **复核。** `fvm flutter assemble` 的 Android Release `kernel_snapshot_program` 应成功；不要只跑 Debug。SDK 升到包含该 Dart 修复后，再评估能否恢复 record。

## Flutter #195989：非 Metal 后端调用 `Texture.fromImage` 导致 GLES 永久内存泄漏与 Vulkan 阻塞 UI 线程

- **问题。** 当前 `.fvmrc` 锁定的 Flutter SDK 在 `flutter_gpu/texture.cc` 的 `GetTextureFromImage` 中会在 UI 线程构造临时 `impeller::AiksContext`（每次 `gpu.Texture.fromImage` 调用两次）：
  1. 在 Impeller **OpenGL ES 后端**（Windows ANGLE、Linux OpenGL、Android GLES 回退机型）上，UI 线程没有当前 GL Context，构造 `ContentContext` 提交的 1×1 空纹理 blit 会被放进 UI 线程的 `ReactorGLES` 延迟队列且永不消费，导致共享 `GpuSubmissionTracker` 水位线永久卡死。只要调用过 1 次 `Texture.fromImage`，后续应用渲染的每一帧都会持续泄漏 `HostBuffer`，直至花屏或 OOM。
  2. 在 Impeller **Vulkan 后端**（Android Vulkan 机型）上，该临时 `AiksContext` 析构时会在 UI 线程触发两次 `vkDeviceWaitIdle`，造成明显 UI 掉帧，并与 Raster 线程的并发提交产生外部同步冲突。
- **上游。** [问题 #195989](https://github.com/flutter/flutter/issues/195989)（`flutter_gpu` 仍处于待修复状态）。
- **规避。** 借鉴 `flutter_scene`（`_ImpellerGpuHost._wrapsImages`）策略，在 `_GpuRenderer` 中仅对 Apple Metal（macOS / iOS）启用 `gpu.Texture.fromImage` 与 GPU 宽色域 RGBA8 回读；其他平台放开 Flutter GPU 粒子批绘与特效链，但不调用 `Texture.fromImage`：
  1. `effects()` 改用 `ui.Image.toByteData(rawRgba)` 读出像素并通过复用的 `gpu.Texture.overwrite()` 上传；
  2. `drawAtlas` 首次通过 `toByteData(rawRgba)` + `overwrite()` 上传并按 `ui.Image` 身份做有界 LRU 缓存（最多 16 张，`releaseTextures()` 时释放），后续帧直接复用；
  3. `read()` 跳过 GPU Blit，直接调用 `ui.Image.toByteData(rawRgba)` 并照常等待已提交的 GPU 命令队列完成校验。
- **位置。** [_GpuRenderer](../../lib/shared/services/compose/gpu_renderer.dart)、[_GpuParticles](../../lib/shared/services/compose/gpu_particles.dart)、[ComposeCanvasRenderer](../../lib/shared/services/compose/canvas_renderer.dart)
- **复核。** 当 Flutter SDK 修复 `GetTextureFromImage` 不再在 UI 线程构造 `AiksContext` 后，在 Windows（ANGLE/GLES）、Linux（OpenGL）及 Android（GLES 与 Vulkan 真机）分别连续渲染 300+ 帧，验证 PSS/Graphics 内存曲线平稳、无 UI 线程 `vkDeviceWaitIdle` 阻塞、且 `enableGpu: true` 与 `enableGpu: false` 的帧画面方向和像素一致，再评估恢复非 Metal 后端的 `Texture.fromImage` 路径并清理本条目。
