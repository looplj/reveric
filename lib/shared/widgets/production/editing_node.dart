// 职责: 展示剪辑工程的首帧、时长和失效状态，从节点打开工程、预览或导出为关联视频节点。
// 关联文件:
//   lib/shared/widgets/production/node_card.dart
//   lib/shared/widgets/production/node_bar.dart
//   lib/shared/widgets/editing/preview_dialog.dart
//   lib/shared/widgets/editing/canvas_shell.dart
//   lib/shared/services/editing/render_service.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/production.json
//   assets/translations/zh-CN/production.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/file-access.md
import 'platform_adapter.dart';
import 'dart:async';
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../editing/preview_dialog.dart';
import '../../providers/editing.dart';
import '../../database/novel_content_database.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../services/production/canvas_service.dart';
import '../../services/production/ffmpeg_runner.dart';
import '../../services/editing/session.dart';
import '../editing/controller.dart';
import '../../theme/theme.dart';
import '../editing/canvas_shell.dart';
import '../editing/export_dialog.dart';
import '../editing/support.dart' show editingTimecode;
import 'board_source.dart';
import 'support.dart';

class ProductionEditingNode extends HookWidget {
  const ProductionEditingNode({
    super.key,
    required this.node,
    required this.meta,
  });
  final CanvasNode node;
  final ProductionProjectMeta meta;
  @override
  Widget build(BuildContext context) {
    final enabled = TickerMode.valuesOf(context).enabled;
    final frames = meta.frames;
    final revision = meta.version;
    final readFrame = meta.readFrame;
    final cached = useMemoized(() => <(String, int), Uint8List>{}, [
      node.editingId,
      meta.frameKey,
    ]);
    final token = useMemoized(MediaCancellation.new, [
      node.editingId,
      meta.frameKey,
      enabled,
    ]);
    useEffect(
      () => () {
        unawaited(token.cancel());
      },
      [token],
    );
    final frame = useFuture(
      useMemoized(() async {
        if (!enabled ||
            frames == null ||
            frames == 0 ||
            revision == null ||
            readFrame == null) {
          return null;
        }
        final key = (node.editingId!, revision);
        if (cached[key] case final bytes?) {
          return bytes;
        }
        final bytes = await readFrame(true, token);
        if (bytes != null && !token.cancelled) {
          cached
            ..clear()
            ..[key] = bytes;
        }
        return bytes;
      }, [token]),
      preserveState: false,
    );
    final colors = RevericTheme.colorsOf(context),
        typo = RevericTheme.typographyOf(context);
    final missing = node.editingId == null || meta.missing;
    final open = CanvasEditingScope.maybeOf(context)?.open;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTap: missing || !meta.canOpen || open == null
          ? null
          : () => productionRun(context, () => open(node.id)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (frame.data case final bytes?)
            Image.memory(bytes, fit: BoxFit.cover, cacheWidth: 640)
          else
            Center(
              child: missing
                  ? const SizedBox.shrink()
                  : Tooltip(
                      message: context.t(
                        frame.hasError
                            ? LocaleKeys.commonLoadFailed
                            : LocaleKeys.editingTitle,
                      ),
                      child: RevericIcon(
                        frame.hasError
                            ? RevericIcons.broken_image_outlined
                            : RevericIcons.movie_outlined,
                        color: frame.hasError ? colors.error : colors.textMuted,
                      ),
                    ),
            ),
          if (missing)
            Center(
              child: Text(
                context.t(LocaleKeys.productionEditingMissing),
                style: typo.uiSmall.copyWith(color: colors.error),
              ),
            )
          else if (frames != null)
            Positioned(
              right: RevericSpacing.sm,
              bottom: RevericSpacing.sm,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(RevericRadius.small),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: RevericSpacing.xs,
                    vertical: RevericSpacing.xxs,
                  ),
                  child: Text(
                    editingTimecode(frames, meta.fps!),
                    style: typo.uiTiny.copyWith(color: colors.textPrimary),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 从画布工具条直接导出成片节点，不切换到剪辑页。
Future<void> exportProductionEditing(
  BuildContext context,
  ProductionCanvasService service,
  CanvasNode node,
) async {
  final editing = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(canvasEditingProvider(service));
  final row = await service.requireEditingNode(node.id);
  if (!context.mounted) {
    return;
  }
  final target = (work: editing.projects.work, editingId: row.id);
  final renderer = editing.openRenderer(target);
  try {
    await showEditingExport(
      context,
      platform: productionPlatform(context).editingPlatform,
      renderer: renderer,
      document: row.document,
      title: row.title,
      onExportNode: (file, name) async {
        await editing.addOutput(target, node, file, name, MediaCancellation());
      },
    );
  } finally {
    await renderer.dispose();
  }
}

/// 只读打开这一版工程，画布与剪辑工作台共用实时播放和截帧。
Future<void> previewProductionEditing(
  BuildContext context,
  ProductionCanvasService service,
  CanvasNode node,
) async {
  final editingId = node.editingId;
  if (editingId == null) {
    return;
  }
  final editing = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(canvasEditingProvider(service));
  final row = await editing.projects.read(editingId);
  if (row.document.totalFrames == 0 || !context.mounted) {
    return;
  }
  final renderer = editing.openRenderer((
    work: editing.projects.work,
    editingId: editingId,
  ));
  final session = EditingSession(editing.projects, editingId, readOnly: true)
    ..document = row.document
    ..title = row.title;
  final controller = EditingController(session);
  try {
    final touch = productionPlatform(context).touch;
    final add = ProductionFrameChatScope.forNode(context, service, node.id);
    final navigator = Navigator.of(context, rootNavigator: true);
    if (!navigator.mounted) {
      return;
    }
    final theme = RevericTheme.of(context);
    final route = DialogRoute<void>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      builder: (_) => RevericTheme(
        data: theme,
        child: EditingPreviewDialog(
          controller: controller,
          renderer: renderer,
          touch: touch,
          onAddFrame: add,
        ),
      ),
    );
    await navigator.push(route);
    await route.completed;
  } finally {
    controller.dispose();
    session.dispose();
    await renderer.dispose();
  }
}
