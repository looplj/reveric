// 职责: 管理剪辑工程格式选择、跨平台交付操作。
// 关联文件:
//   lib/shared/widgets/editing/export_dialog.dart
//   lib/shared/widgets/editing/host.dart
//   lib/shared/services/editing/project_export.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/file-access.md
import 'dart:async';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/reveric_button.dart';
import '../../components/reveric_select.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../logger/app_logger.dart';
import '../../models/editing/document.dart';
import '../../services/editing/project_export.dart';
import '../../services/editing/render_service.dart';
import '../../services/production/ffmpeg_runner.dart';
import '../../theme/theme.dart';
import 'export_dialog.dart';
import 'host.dart';
import 'support.dart';

final _log = AppLogger.forModule('EditingProjectDelivery');

class EditingProjectDelivery extends HookWidget {
  const EditingProjectDelivery({
    super.key,
    required this.renderer,
    required this.document,
    required this.title,
    required this.platform,
    required this.movie,
  });

  final EditingRenderService renderer;
  final EditingDocument document;
  final String title;
  final EditingPlatform platform;
  final Widget Function(Widget picker) movie;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final format = useState('mp4');
    final run = useState<MediaCancellation?>(null);
    final progress = useState(0.0);
    final failed = useState(false);
    final result = useState<EditingDelivery?>(null);
    final busy = run.value != null;
    final mobile = platform.presentPanel != null;

    useEffect(() {
      final token = run.value;
      return () {
        if (token != null) {
          unawaited(token.cancel());
        }
      };
    }, [run.value]);

    final picker = EditingExportField(
      label: context.t(LocaleKeys.editingProjectFormat),
      child: RevericSelect<String>(
        value: format.value,
        items: [
          const RevericSelectItem(
            value: 'mp4',
            label: 'MP4',
            icon: RevericIcons.movie_outlined,
          ),
          RevericSelectItem(
            value: 'jianying',
            label: context.t(LocaleKeys.editingProjectJianying),
            icon: RevericIcons.scissors_outlined,
          ),
          if (!mobile)
            const RevericSelectItem(
              value: 'capcut',
              label: 'CapCut',
              icon: RevericIcons.scissors_outlined,
            ),
          const RevericSelectItem(
            value: 'fcpxml',
            label: 'Final Cut Pro XML',
            icon: RevericIcons.file_text,
          ),
          const RevericSelectItem(
            value: 'otio',
            label: 'OpenTimelineIO',
            icon: RevericIcons.file_text,
          ),
          const RevericSelectItem(
            value: 'xml',
            label: 'Premiere Pro XML',
            icon: RevericIcons.file_text,
          ),
        ],
        onChanged: (v) {
          format.value = v;
          failed.value = false;
        },
      ),
    );
    if (format.value == 'mp4') {
      return movie(picker);
    }

    Future<void> export() async {
      if (run.value != null) {
        return;
      }
      final token = MediaCancellation();
      run.value = token;
      progress.value = 0;
      failed.value = false;
      final clean = title
          .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ')
          .trim()
          .replaceFirst(RegExp(r'^\.+'), '');
      final name = clean.isEmpty
          ? 'Reveric'
          : String.fromCharCodes(clean.runes.take(48));
      final selected = format.value;
      try {
        final delivered = await platform.deliverProject(name, (folder) async {
          final frozen = await renderer.projects.pinCompose(
            document,
            cancellation: token,
          );
          await EditingProjectExportOrchestrator().export(
            document: frozen,
            renderer: renderer,
            directory: folder,
            title: title,
            format: selected,
            cancellation: token,
            portable: mobile,
            progress: (_, v) {
              if (context.mounted) {
                progress.value = v;
              }
            },
          );
        }, token);
        if (context.mounted) {
          result.value = delivered;
        }
      } catch (error, stack) {
        if (!token.cancelled) {
          _log.error(
            'project export failed format=$selected',
            error: error,
            stackTrace: stack,
          );
          if (context.mounted) {
            failed.value = true;
          }
        }
      } finally {
        if (context.mounted) {
          run.value = null;
        }
      }
    }

    final spec =
        '${document.ratio} · ${document.fps} fps · ${editingTimecode(document.totalFrames, document.fps)}';
    final trackSummary = context.t(
      LocaleKeys.editingTrackSummary,
      namedArgs: {
        'tracks': '${document.tracks.length}',
        'clips': '${document.clips.length}',
      },
    );

    final Widget body;
    if (result.value case final delivery?) {
      body = EditingExportStatusCard(
        icon: RevericIcons.check_circle,
        color: colors.success,
        title: context.t(LocaleKeys.editingProjectDelivered),
        detail: spec,
        extra: delivery.path == null
            ? null
            : SelectableText(
                delivery.path!,
                style: typo.mono.copyWith(color: colors.textMuted),
              ),
      );
    } else if (busy) {
      body = Container(
        padding: const EdgeInsets.all(RevericSpacing.x2l),
        decoration: BoxDecoration(
          color: colors.surfaceContainer,
          borderRadius: BorderRadius.circular(RevericRadius.large),
          border: Border.all(color: colors.borderSubtle),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    context.t(LocaleKeys.editingExporting),
                    style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                  ),
                ),
                const SizedBox(width: RevericSpacing.sm),
                Text(
                  '${(progress.value * 100).floor()}%',
                  style: typo.mono.copyWith(
                    color: colors.textSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: RevericSpacing.md),
            EditingExportProgressBar(value: progress.value),
          ],
        ),
      );
    } else {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          EditingExportSummary(spec: spec, detail: trackSummary),
          const SizedBox(height: RevericSpacing.x2l),
          picker,
          if (failed.value) ...[
            const SizedBox(height: RevericSpacing.x2l),
            EditingExportStatusCard(
              icon: RevericIcons.warning_circle,
              color: colors.warningText,
              title: context.t(LocaleKeys.commonSaveFailed),
            ),
          ],
        ],
      );
    }

    final header = EditingExportHeader(
      title: context.t(
        LocaleKeys.editingExportTitle,
        namedArgs: {'episode': title},
      ),
      subtitle: context.t(LocaleKeys.editingExportByTimeline),
      onClose: busy ? null : () => Navigator.pop(context),
    );

    final footer = Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        if (result.value == null) ...[
          RevericButton.secondary(
            label: context.t(
              busy ? LocaleKeys.editingCancelExport : LocaleKeys.commonCancel,
            ),
            onPressed: busy
                ? () => run.value?.cancel()
                : () => Navigator.pop(context),
          ),
          const SizedBox(width: RevericSpacing.sm),
          RevericButton.primary(
            icon: mobile
                ? RevericIcons.share_outlined
                : RevericIcons.download_simple,
            label: context.t(
              mobile ? LocaleKeys.commonShare : LocaleKeys.commonExport,
            ),
            loading: busy,
            onPressed: busy || document.totalFrames == 0 ? null : export,
          ),
        ] else
          RevericButton.primary(
            label: context.t(LocaleKeys.commonDone),
            onPressed: () => Navigator.pop(context),
          ),
      ],
    );

    return EditingExportShell(
      touch: mobile,
      canClose: !busy,
      header: header,
      body: body,
      footer: footer,
    );
  }
}
