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
