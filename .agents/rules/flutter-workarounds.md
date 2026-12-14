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
