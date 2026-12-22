// 职责: 导演台顶栏导出 — 选择截图或视频，弹窗渲染并预览结果，可把结果加入制作画布。
// 关联文件:
//   lib/shared/services/production/staging_export_orchestrator.dart
//   lib/shared/providers/asset_resources.dart
//   lib/shared/services/screenplay/staging.dart
//   lib/shared/widgets/screenplay/director_workspace.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/state-management.md
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../components/reveric_button.dart';
import '../../components/reveric_context_menu.dart';
import '../../components/reveric_dialog.dart';
import '../../components/reveric_icon_button.dart';
import '../../logger/app_logger.dart';
import '../../models/production/library_asset.dart';
import '../../providers/asset_resources.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../services/director/export_task.dart';
import '../../services/director/file_output.dart' show DirectorPreviews;
import '../../services/production/staging_export_orchestrator.dart';
import '../../services/screenplay/staging.dart';
import '../../theme/theme.dart';
import '../director/strings.dart';

final _log = AppLogger.forModule('DirectorExport');

/// 打开导演台的画布节点：导出结果加入画布时挂在它右侧。
typedef ScreenplayDirectorCanvas = ({
  DirectorSource source,
  DirectorPreviews previews,
  DirectorOutputs outputs,
});

/// 平台宿主可提供菜单、进度面板与媒体组件。
abstract interface class DirectorExportPresentation {
  Future<bool?> chooseStill(BuildContext context);
  Future<void> showExport(
    BuildContext context,
    String title,
    WidgetBuilder body,
  );
  Widget videoPreview(AssetFile media);
  Future<void> share(String path, LibraryAsset asset);
}

class DirectorExportButton extends StatelessWidget {
  const DirectorExportButton({
    super.key,
    required this.binding,
    required this.canvas,
    this.compact = false,
    this.presentation,
  });
  final DirectorSceneBinding binding;
  final ScreenplayDirectorCanvas canvas;
  final DirectorExportPresentation? presentation;

  /// 只显示图标。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final session = binding.session;
    void open({required bool still}) => session.attempt(() async {
      FocusScope.of(context).unfocus();
      await WidgetsBinding.instance.endOfFrame;
      if (!context.mounted) {
        return;
      }
      final snapshot = await binding.freeze();
      if (!context.mounted) {
        return;
      }
      final frame = still ? session.frame.value : null;
      final cameraId = still && session.cameraMode == 'fixed'
          ? session.viewCameraId
          : null;
      Widget body(BuildContext _) => _DirectorExportDialog(
        binding: binding,
        canvas: canvas,
        snapshot: snapshot,
        frame: frame,
        cameraId: cameraId,
        presentation: presentation,
        onExported: () {
          if (context.mounted) {
            session.exportsRevision.value++;
          }
        },
      );
      final mobile = presentation;
      if (mobile != null) {
        await mobile.showExport(
          context,
          tr(context, still ? 'export_still' : 'export_video'),
          body,
        );
      } else {
        await showRevericDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: body,
        );
      }
    });

    void showMenu() {
      final mobile = presentation;
      if (mobile != null) {
        unawaited(() async {
          final still = await mobile.chooseStill(context);
          if (context.mounted && still != null) {
            open(still: still);
          }
        }());
        return;
      }
      final box = context.findRenderObject()! as RenderBox;
      unawaited(
        showRevericContextMenu(
          context: context,
          position:
              box.localToGlobal(box.size.bottomRight(Offset.zero)) +
              const Offset(0, RevericSpacing.xs),
          anchor: Alignment.topRight,
          minWidth: 160,
          entries: [
            RevericMenuItem(
              label: tr(context, 'export_still'),
              icon: RevericIcons.image_outlined,
              onTap: () => open(still: true),
            ),
            RevericMenuItem(
              label: tr(context, 'export_video'),
              icon: RevericIcons.movie_outlined,
              onTap: () => open(still: false),
            ),
          ],
        ),
      );
    }

    return compact
        ? RevericIconButton(
            key: const ValueKey('director-export'),
            icon: RevericIcons.download_simple,
            tooltip: tr(context, 'export'),
            onPressed: session.playing ? null : showMenu,
          )
        : RevericButton.primary(
            key: const ValueKey('director-export'),
            icon: RevericIcons.download_simple,
            label: tr(context, 'export'),
            size: RevericButtonSize.compact,
            onPressed: session.playing ? null : showMenu,
          );
  }
}

class _DirectorExportDialog extends HookConsumerWidget {
  const _DirectorExportDialog({
    required this.binding,
    required this.canvas,
    required this.snapshot,
    required this.onExported,
    required this.frame,
    required this.cameraId,
    required this.presentation,
  });
  final DirectorSceneBinding binding;
  final ScreenplayDirectorCanvas canvas;
  final DirectorSnapshot snapshot;
  final VoidCallback onExported;
  final DirectorExportPresentation? presentation;

  /// 截图导出的帧和机位；为空机位时按切镜序列取机位。视频按切镜序列导出整段。
  final int? frame;
  final String? cameraId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final still = frame != null;
    final attempt = useState(0);
    final task = useMemoized(ExportTaskOrchestrator.new, [attempt.value]);
    useListenable(task);
    final result = useState<DirectorResult?>(null);
    final failed = useState(false);
    final adding = useState(false);
    final added = useState(false);
    final document = snapshot.document;

    Future<void> render() async {
      try {
        final exported = await canvas.outputs.render(
          canvas.source,
          snapshot,
          task,
          frame: frame,
          cameraId: cameraId,
        );
        onExported();
        if (context.mounted) {
          result.value = exported;
        }
      } catch (error, stack) {
        if (!context.mounted) {
          return;
        }
        if (task.cancelled) {
          Navigator.pop(context);
          return;
        }
        _log.error('Export failed', error: error, stackTrace: stack);
        failed.value = true;
      }
    }

    Future<void> addToCanvas() async {
      adding.value = true;
      try {
        await canvas.outputs.addOutput(result.value!);
        if (!context.mounted) {
          return;
        }
        added.value = true;
        Navigator.pop(context);
      } catch (error, stack) {
        binding.session.report(error, stack);
      } finally {
        if (context.mounted) {
          adding.value = false;
        }
      }
    }

    useEffect(() {
      final rendering = render();
      // 关闭弹窗仅解除观察。渲染仍可能在通知进度，终态后才能释放任务。
      return () => unawaited(rendering.whenComplete(task.dispose));
    }, [task]);

    final running = result.value == null && !failed.value;
    final asset = result.value?.asset;
    final file = asset == null
        ? null
        : ref.watch(
            workAssetFileProvider((
              work: canvas.source.target.work,
              resource: asset.resource,
            )),
          );
    final media = file?.value;
    final preview = asset == null
        ? Center(
            child: failed.value
                ? Text(
                    task.errorCode == 'storage_full'
                        ? context.t(LocaleKeys.editingDiskFull)
                        : tr(context, 'export_failed'),
                    style: typo.uiSmall.copyWith(color: colors.error),
                  )
                : Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: RevericSpacing.x4l,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        LinearProgressIndicator(
                          value: task.total == 0
                              ? null
                              : task.written / task.total,
                        ),
                        const SizedBox(height: RevericSpacing.sm),
                        Text(
                          trArgs(context, 'export_progress', {
                            'done': '${task.written}',
                            'total': '${task.total}',
                          }),
                          style: typo.uiSmall.copyWith(
                            color: colors.textMuted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
          )
        : media == null
        ? Center(
            child: file!.hasError
                ? Text(
                    context.t(LocaleKeys.productionMediaUnavailable),
                    style: typo.uiSmall.copyWith(color: colors.error),
                  )
                : const LinearProgressIndicator(),
          )
        : still
        ? Image.file(media.file, fit: BoxFit.contain)
        : presentation?.videoPreview(media) ?? _VideoPreview(media: media);

    final mobile = presentation;
    final previewPanel = ClipRRect(
      borderRadius: BorderRadius.circular(RevericRadius.medium),
      child: ColoredBox(color: colors.surfaceContainer, child: preview),
    );
    final actions = Wrap(
      alignment: WrapAlignment.end,
      spacing: RevericSpacing.sm,
      runSpacing: RevericSpacing.sm,
      children: [
        if (running)
          RevericButton.secondary(
            label: tr(context, 'cancel'),
            onPressed: task.state == OutputState.cancelling
                ? null
                : task.cancel,
          )
        else ...[
          RevericButton.secondary(
            label: tr(context, 'close'),
            onPressed: adding.value ? null : () => Navigator.pop(context),
          ),
          if (mobile != null && asset != null && media != null)
            RevericButton.secondary(
              label: context.t(LocaleKeys.commonShare),
              onPressed: adding.value
                  ? null
                  : () => binding.session.attempt(() async {
                      adding.value = true;
                      final release = media.handle.retain();
                      try {
                        await mobile.share(media.file.path, asset);
                      } finally {
                        await release();
                        if (context.mounted) {
                          adding.value = false;
                        }
                      }
                    }),
            ),
          if (failed.value)
            RevericButton.primary(
              label: tr(context, 'retry'),
              onPressed: () {
                failed.value = false;
                attempt.value++;
              },
            )
          else
            RevericButton.primary(
              key: const ValueKey('director-export-add'),
              icon: added.value ? RevericIcons.check : null,
              label: tr(
                context,
                added.value ? 'added_to_canvas' : 'add_to_canvas',
              ),
              loading: adding.value,
              onPressed: added.value || adding.value ? null : addToCanvas,
            ),
        ],
      ],
    );
    final content = Column(
      mainAxisSize: mobile == null ? MainAxisSize.min : MainAxisSize.max,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (mobile == null)
          AspectRatio(
            aspectRatio: document.width / document.height,
            child: previewPanel,
          )
        else
          Expanded(child: previewPanel),
        const SizedBox(height: RevericSpacing.lg),
        actions,
      ],
    );
    return PopScope(
      canPop: !running && !adding.value,
      child: mobile != null
          ? Padding(
              padding: const EdgeInsets.all(RevericSpacing.md),
              child: content,
            )
          : RevericDialog.panel(
              width: 560,
              title: Text(
                tr(context, still ? 'export_still' : 'export_video'),
                style: typo.uiSemibold.copyWith(fontSize: typo.body.fontSize),
              ),
              content: content,
            ),
    );
  }
}

/// 导出视频的循环预览，点按暂停 / 继续。
class _VideoPreview extends HookWidget {
  const _VideoPreview({required this.media});
  final AssetFile media;

  @override
  Widget build(BuildContext context) {
    final controller = useMemoized(
      () => VideoPlayerController.file(media.file),
      [media],
    );
    useEffect(() {
      final release = media.handle.retain();
      var closed = false;
      Future<void> play() async {
        try {
          await controller.initialize();
          if (!closed) {
            await controller.setLooping(true);
          }
          if (!closed) {
            await controller.play();
          }
        } catch (error, stack) {
          _log.error('Open video failed', error: error, stackTrace: stack);
        }
      }

      unawaited(play());
      return () {
        closed = true;
        unawaited(controller.dispose().whenComplete(release));
      };
    }, [controller, media]);
    useListenable(controller);
    if (controller.value.hasError) {
      return Center(
        child: Text(context.t(LocaleKeys.productionMediaUnavailable)),
      );
    }
    if (!controller.value.isInitialized) {
      return const SizedBox.shrink();
    }
    return GestureDetector(
      onTap: () =>
          controller.value.isPlaying ? controller.pause() : controller.play(),
      child: Center(
        child: AspectRatio(
          aspectRatio: controller.value.aspectRatio,
          child: VideoPlayer(controller),
        ),
      ),
    );
  }
}
