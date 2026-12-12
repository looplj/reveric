// 职责: 将画布作品的移动入口接到统一横屏制片工作台。
// 关联文件:
//   lib/mobile/pages/workspace_editor_page.dart
//   lib/mobile/features/production/workspace_page.dart

import 'workspace_page.dart';

class MobileProductionCanvasPage extends MobileProductionWorkspacePage {
  const MobileProductionCanvasPage({
    super.key,
    required super.novel,
    super.openChatOnEntry,
    super.initialChatHandoff,
  }) : super.canvas();
}
