// 职责: 管理剪辑工程格式选择、兼容性摘要及跨平台交付操作。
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
//   .agents/rules/file-access.md
import 'dart:async';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import '../../components/reveric_button.dart';
import '../../components/reveric_dialog.dart';
import '../../components/reveric_select.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../logger/app_logger.dart';
import '../../models/editing/document.dart';
import '../../services/editing/project_export.dart';
import '../../services/editing/render_service.dart';
import '../../services/production/ffmpeg_runner.dart';
import '../../theme/theme.dart';
import 'host.dart';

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
    final plan = useMemoized(
      () => format.value == 'mp4'
          ? null
          : EditingProjectPlan(document, format.value),
      [document, format.value],
    );
    useEffect(() {
      final token = run.value;
      return () {
        if (token != null) {
          unawaited(token.cancel());
        }
      };
    }, [run.value]);
    final picker = Padding(
      padding: const EdgeInsets.symmetric(vertical: RevericSpacing.sm),
      child: Row(
        children: [
          Expanded(
            child: Text(
              context.t(LocaleKeys.editingProjectFormat),
              style: typo.uiMedium.copyWith(color: colors.textPrimary),
            ),
          ),
          Flexible(
            child: RevericSelect<String>(
              value: format.value,
              items: [
                const RevericSelectItem(value: 'mp4', label: 'MP4'),
                RevericSelectItem(
                  value: 'jianying',
                  label: context.t(LocaleKeys.editingProjectJianying),
                ),
                if (!mobile)
                  const RevericSelectItem(value: 'capcut', label: 'CapCut'),
                const RevericSelectItem(
                  value: 'fcpxml',
                  label: 'Final Cut Pro XML',
                ),
                const RevericSelectItem(value: 'otio', label: 'OpenTimelineIO'),
                const RevericSelectItem(
                  value: 'xml',
                  label: 'Premiere Pro XML',
                ),
              ],
              onChanged: (v) {
                format.value = v;
                failed.value = false;
              },
            ),
          ),
        ],
      ),
    );
    if (plan == null) {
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

    final heading = Text(
      context.t(LocaleKeys.editingExportTitle, namedArgs: {'episode': title}),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: typo.uiSemibold.copyWith(color: colors.textPrimary),
    );
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!busy && result.value == null) picker,
        Text(
          context.t(
            LocaleKeys.editingProjectSummary,
            namedArgs: {
              'count': '${plan.editable}',
              'issues': '${plan.warnings.length}',
            },
          ),
          style: typo.uiSmall.copyWith(color: colors.textSecondary),
        ),
        if (busy) ...[
          const SizedBox(height: RevericSpacing.sm),
          LinearProgressIndicator(value: progress.value),
        ],
        if (failed.value)
          Text(
            context.t(LocaleKeys.commonSaveFailed),
            style: typo.uiSmall.copyWith(color: colors.warningText),
          ),
        if (result.value case final delivery?) ...[
          Text(
            context.t(LocaleKeys.editingProjectDelivered),
            style: typo.uiMedium.copyWith(color: colors.success),
          ),
          if (delivery.path != null)
            SelectableText(
              delivery.path!,
              style: typo.uiSmall.copyWith(color: colors.textMuted),
            ),
        ],
      ],
    );
    final footer = Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        if (result.value == null) ...[
          RevericButton.text(
            label: context.t(LocaleKeys.commonCancel),
            onPressed: busy
                ? () => run.value?.cancel()
                : () => Navigator.pop(context),
          ),
          const SizedBox(width: RevericSpacing.sm),
          RevericButton.primary(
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
    final content = Column(
      mainAxisSize: mobile ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (mobile) heading,
        Flexible(child: SingleChildScrollView(child: body)),
        const SizedBox(height: RevericSpacing.lg),
        footer,
      ],
    );
    return PopScope(
      canPop: !busy,
      child: mobile
          ? Padding(
              padding: const EdgeInsets.all(RevericSpacing.md),
              child: content,
            )
          : RevericDialog.panel(width: 560, title: heading, content: content),
    );
  }
}
