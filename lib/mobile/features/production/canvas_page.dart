// 职责: 将画布作品的移动入口接到统一制片工作台。
// 关联文件:
//   lib/mobile/pages/novel_chat_page.dart
//   lib/mobile/features/production/workspace_page.dart

import 'workspace_page.dart';

class MobileProductionCanvasPage extends MobileProductionWorkspacePage {
  const MobileProductionCanvasPage({
    super.key,
    required super.novel,
    super.source,
    super.canvasId,
    super.nodeId,
    super.seasonId,
    super.hasMultipleSeasons,
    super.onAttachReference,
  }) : super.canvas();
}
