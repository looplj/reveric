// 职责: 在制作画布和指定剪辑工程间整窗切换，校验节点归属并统一离开保存。
// 关联文件:
//   lib/shared/widgets/editing/region.dart
//   lib/shared/widgets/production/history_region.dart
//   lib/shared/widgets/production/editing_node.dart
//   lib/shared/widgets/production/canvas_overlay.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import '../../database/app_database.dart' show Novel;
import '../production/canvas_overlay.dart';
import '../../services/production/canvas_service.dart';
import 'host.dart';
import 'region.dart';

class CanvasEditingShell extends HookWidget {
  const CanvasEditingShell({
    super.key,
    required this.novel,
    this.episodeId,
    required this.registerFlush,
    required this.builder,
    required this.platform,
    required this.readCanvasService,
  });
  final Novel novel;
  final String? episodeId;
  final ValueChanged<Future<void> Function()?> registerFlush;
  final EditingPlatform platform;
  final ProductionCanvasService Function(BuildContext context)
  readCanvasService;
  final Widget Function(ValueChanged<Future<void> Function()?> register)
  builder;
  @override
  Widget build(BuildContext context) {
    final service = readCanvasService(context);
    final overlay = CanvasWorkOverlayScope.maybeOf(context);
    final overlayRef = useRef(overlay)..value = overlay;
    final editingId = useState<String?>(null);
    final canvasFlush = useRef<Future<void> Function()?>(null);
    final editingFlush = useRef<Future<void> Function()?>(null);
    final registration = useRef(registerFlush)..value = registerFlush;
    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          registration.value(() async {
            await editingFlush.value?.call();
            await canvasFlush.value?.call();
          });
        }
      });
      return () => registration.value(null);
    }, [service]);
    Future<void> open(String nodeId) async {
      await canvasFlush.value?.call();
      await editingFlush.value?.call();
      final project = await service.requireEditingNode(nodeId);
      if (!context.mounted) {
        return;
      }
      final bus = overlayRef.value;
      bus?.coverEditing(() async {
        editingId.value = null;
        bus.uncoverEditing();
      });
      editingId.value = project.id;
    }

    return CanvasEditingScope(
      open: open,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ExcludeFocus(
            excluding: editingId.value != null,
            child: TickerMode(
              enabled: editingId.value == null,
              child: Offstage(
                offstage: editingId.value != null,
                child: builder((flush) => canvasFlush.value = flush),
              ),
            ),
          ),
          if (editingId.value case final id?)
            EditingRegion(
              key: ValueKey((novel.id, id)),
              novelId: novel.id,
              identity: (
                path: novel.contentDatabasePath!,
                episodeId: episodeId,
              ),
              editingId: id,
              platform: platform,
              onClose: () {
                editingId.value = null;
                overlayRef.value?.uncoverEditing();
              },
              registerFlush: (flush) => editingFlush.value = flush,
            ),
        ],
      ),
    );
  }
}

class CanvasEditingScope extends InheritedWidget {
  const CanvasEditingScope({
    super.key,
    required this.open,
    required super.child,
  });
  final Future<void> Function(String nodeId) open;
  static CanvasEditingScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CanvasEditingScope>();
  @override
  bool updateShouldNotify(CanvasEditingScope oldWidget) =>
      open != oldWidget.open;
}
