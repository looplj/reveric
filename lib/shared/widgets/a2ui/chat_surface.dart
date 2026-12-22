// 职责: 将宿主提供的作品和打开资源回调限定到当前只读聊天界面。
// 关联文件:
//   lib/shared/widgets/a2ui/chat_catalog.dart
//   lib/shared/widgets/a2ui/surface_view.dart
//   lib/shared/providers/workspace_navigation_provider.dart

import 'package:flutter/widgets.dart';

import '../../models/work_ref.dart';
import '../../providers/workspace_navigation_provider.dart';
import 'chat_catalog.dart';
import 'session.dart';
import 'surface_view.dart';

/// 打开当前作品内的制作画布，[nodeId] 非空时选中并定位到该节点。
typedef ChatOpenCanvasCallback = void Function(String canvasId, {String? nodeId});

/// 由消息宿主持有并释放 session。作品身份与导航始终来自应用，不从模型读取。
class ChatA2uiSurface extends InheritedWidget {
  ChatA2uiSurface({
    super.key,
    required A2uiSurfaceSession session,
    required this.work,
    this.onOpenResource,
    this.onOpenCanvas,
    this.onOpenMedia,
  }) : super(child: _surface(session, work));

  final WorkRef work;
  final ValueChanged<WorkspaceNavigationRequest>? onOpenResource;
  final ChatOpenCanvasCallback? onOpenCanvas;
  final ValueChanged<String>? onOpenMedia;

  static Widget _surface(A2uiSurfaceSession session, WorkRef work) {
    if (!identical(session.catalog, chatA2uiCatalog) ||
        work.workId.trim().isEmpty) {
      throw ArgumentError('Chat requires a work and the read-only catalog.');
    }
    return A2uiSurfaceView(key: ValueKey(work), session: session);
  }

  static ChatA2uiSurface of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatA2uiSurface>()!;

  @override
  bool updateShouldNotify(ChatA2uiSurface oldWidget) =>
      work != oldWidget.work ||
      onOpenResource != oldWidget.onOpenResource ||
      onOpenCanvas != oldWidget.onOpenCanvas ||
      onOpenMedia != oldWidget.onOpenMedia;
}
