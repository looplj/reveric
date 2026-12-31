// 职责: 导出成片：先选文件名、分辨率、编码与字幕方式，再展示合成进度与取消，校验完成后交付成片文件或画布视频节点。
// 关联文件:
//   lib/shared/services/editing/render_service.dart
//   lib/shared/widgets/editing/project_delivery.dart
//   lib/desktop/features/production/region.dart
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
import 'dart:io';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../components/reveric_button.dart';
import '../../components/reveric_dialog.dart';
import '../../components/reveric_icon_button.dart';
import '../../components/reveric_segmented_control.dart';
import '../../components/reveric_select.dart';
import '../../components/reveric_text_field.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../logger/app_logger.dart';
import '../../models/editing/document.dart';
import '../../models/production/media.dart';
import '../../models/production/settings.dart';
import '../../services/editing/render_service.dart';
import '../../services/editing/service.dart';
import '../../services/production/ffmpeg_runner.dart';
import '../../services/production/media_service.dart';
import '../../theme/theme.dart';
import 'host.dart';
import 'project_delivery.dart';
import 'support.dart';

final _log = AppLogger.forModule('EditingExport');

enum _Phase { form, running, ready, saved, added }

const _steps = ['verify', 'render', 'assemble', 'validate'];
const _dialogWidth = 540.0;
const _twoColumnMinWidth = 380.0;
const _segmentHeight =
    RevericSizes.fieldHeight - 2 * RevericSizes.segmentTrackPadding;

class EditingExportDialog extends HookWidget {
  const EditingExportDialog({
    super.key,
    required this.renderer,
    required this.document,
    required this.title,
    required this.deliverExport,
    this.formatPicker,
    this.touch = false,
    this.onExportNode,
  });

  final EditingRenderer renderer;
  final EditingDocument document;

  /// 剧集名，用在标题和默认文件名。
  final String title;
  final EditingDeliver deliverExport;
  final Widget? formatPicker;
  final bool touch;
  final Future<void> Function(File file, String name)? onExportNode;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final token = useRef(MediaCancellation());
    final phase = useState(_Phase.form);
    final res = useState(ProductionSettings.defaultResolution);
    final videoCodec = useValueNotifier('h264');
    final subtitles = useState(EditingSubtitles.burn);
    final watermark = useState<EditingWatermarkCorner?>(null);
    final name = useTextEditingController(
      text: title.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ').trim(),
    );

    String outputName() {
      final stem = name.text.trim();
      return '${stem.isEmpty ? 'film' : stem}.mp4';
    }

    final progress = useState(0.0);
    final stage = useState('verify');
    final failed = useState<Object?>(null);
    final saving = useState(false);
    final output = useRef<EncodedMedia?>(null);
    final savedPath = useState<String?>(null);
    final operation = useRef<Future<void>?>(null);
    final size = ProductionSettings.dimensions(document.ratio, res.value);
    final textCount = document.clips
        .where((c) => document.track(c.trackId).role == EditingRole.subtitle)
        .length;

    Future<void> render() async {
      failed.value = null;
      progress.value = 0;
      stage.value = 'verify';
      token.value = MediaCancellation();
      phase.value = _Phase.running;
      try {
        final result = await renderer.render(
          document,
          cancellation: token.value,
          resolution: res.value,
          videoCodec: videoCodec.value,
          subtitles: subtitles.value,
          watermark: watermark.value,
          progress: (step, value) {
            if (context.mounted) {
              stage.value = step;
              progress.value = value;
            }
          },
        );
        if (token.value.cancelled || !context.mounted) {
          await result.dispose();
          throw const MediaException(MediaFailure.cancelled);
        }
        output.value = result;
        phase.value = _Phase.ready;
      } catch (error, stack) {
        _log.error('failed', error: error, stackTrace: stack);
        if (context.mounted) {
          failed.value = error;
          phase.value = _Phase.ready;
        }
      }
    }

    useEffect(() {
      return () {
        unawaited(() async {
          await token.value.cancel();
          await operation.value;
          await output.value?.dispose();
        }());
      };
    }, const []);

    Future<void> save() async {
      saving.value = true;
      failed.value = null;
      final fileName = outputName();
      try {
        if (onExportNode != null) {
          await onExportNode!(output.value!.file, fileName);
          if (context.mounted) {
            phase.value = _Phase.added;
          }
          return;
        }
        final delivery = await deliverExport(
          context,
          output.value!.file,
          fileName,
          subtitles.value == EditingSubtitles.srt
              ? EditingRenderService.srt(document)
              : null,
        );
        if (delivery != null && context.mounted) {
          savedPath.value = delivery.path;
          phase.value = _Phase.saved;
        }
      } catch (error, stack) {
        _log.error('save failed', error: error, stackTrace: stack);
        if (context.mounted) {
          failed.value = error;
        }
      } finally {
        if (context.mounted) {
          saving.value = false;
        }
      }
    }

    void start() {
      if (phase.value != _Phase.form) {
        return;
      }
      operation.value = () async {
        await render();
        if (context.mounted && output.value != null && onExportNode != null) {
          await save();
        }
      }();
    }

    void retrySave() {
      if (!saving.value && phase.value == _Phase.ready) {
        operation.value = save();
      }
    }

    String? failure() {
      final error = failed.value;
      if (error == null) {
        return null;
      }
      return context.t(
        error is MediaException && error.reason == MediaFailure.cancelled
            ? LocaleKeys.editingCancelled
            : error is EditingInsufficientSpace
            ? LocaleKeys.editingDiskFull
            : error is EditingSourceProblem
            ? LocaleKeys.editingSourceMissing
            : error is MediaException &&
                  error.reason == MediaFailure.invalid_media
            ? LocaleKeys.editingInvalidMedia
            : output.value == null
            ? LocaleKeys.editingRenderFailed
            : LocaleKeys.commonSaveFailed,
      );
    }

    final hidden = document.tracks.where((t) => t.hidden).toList();
    final muted = document.tracks
        .where((t) => t.kind == 'audio' && t.muted)
        .toList();
    final audioTracks = document.tracks
        .where((t) => t.kind == 'audio' && !t.muted)
        .length;
    final spec =
        '${document.ratio} · ${size.$1}×${size.$2} · ${document.fps} fps · ${editingTimecode(document.totalFrames, document.fps)}';
    final soundSummary = [
      context.t(
        LocaleKeys.editingExportSound,
        namedArgs: {'count': '$audioTracks'},
      ),
      if (muted.isNotEmpty)
        context.t(
          LocaleKeys.editingExportMuted,
          namedArgs: {
            'tracks': muted.map((t) => editingTrackName(context, t)).join('、'),
          },
        ),
    ].join(' · ');

    final watermarkField = EditingExportField(
      label: context.t(LocaleKeys.editingExportWatermark),
      helper: context.t(LocaleKeys.editingExportWatermarkDetail),
      child: RevericSelect<EditingWatermarkCorner?>(
        value: watermark.value,
        items: [
          for (final corner in [null, ...EditingWatermarkCorner.values])
            RevericSelectItem(
              value: corner,
              label: context.t(switch (corner) {
                null => LocaleKeys.commonNone,
                EditingWatermarkCorner.top_left =>
                  LocaleKeys.editingPositionTopLeft,
                EditingWatermarkCorner.top_right =>
                  LocaleKeys.editingPositionTopRight,
                EditingWatermarkCorner.bottom_left =>
                  LocaleKeys.editingPositionBottomLeft,
                EditingWatermarkCorner.bottom_right =>
                  LocaleKeys.editingPositionBottomRight,
              }),
            ),
        ],
        onChanged: (corner) => watermark.value = corner,
      ),
    );

    final body = switch (phase.value) {
      _Phase.form => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          EditingExportSummary(spec: spec, detail: soundSummary),
          const SizedBox(height: RevericSpacing.x2l),
          if (formatPicker != null) ...[
            formatPicker!,
            const SizedBox(height: RevericSpacing.lg),
          ],
          RevericTextField(
            controller: name,
            autocorrect: false,
            label: context.t(LocaleKeys.editingExportFile),
            suffixIcon: Padding(
              padding: const EdgeInsets.only(
                left: RevericSpacing.xs,
                right: RevericSpacing.lg,
              ),
              child: Text(
                '.mp4',
                style: typo.uiSmall.copyWith(color: colors.textMuted),
              ),
            ),
            suffixIconConstraints: const BoxConstraints(
              minWidth: 0,
              minHeight: 0,
            ),
          ),
          const SizedBox(height: RevericSpacing.x2l),
          Divider(
            height: RevericSizes.dividerThickness,
            color: colors.borderSubtle,
          ),
          const SizedBox(height: RevericSpacing.x2l),
          EditingExportField(
            label: context.t(LocaleKeys.editingPicture),
            detail: context.t(
              LocaleKeys.editingExportPictureDetail,
              namedArgs: {
                'ratio': document.ratio,
                'size': '${size.$1}×${size.$2}',
              },
            ),
            child: RevericSegmentedControl<String>(
              selected: res.value,
              height: _segmentHeight,
              segments: [
                for (final value in ProductionSettings.resolutions)
                  RevericSegment(
                    value: value,
                    label: ProductionSettings.resolutionLabel(value),
                  ),
              ],
              onChanged: (v) => res.value = v,
            ),
          ),
          const SizedBox(height: RevericSpacing.x2l),
          LayoutBuilder(
            builder: (context, constraints) {
              final codecField = _ExportCodecField(videoCodec);
              if (touch || constraints.maxWidth < _twoColumnMinWidth) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    codecField,
                    const SizedBox(height: RevericSpacing.x2l),
                    watermarkField,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: codecField),
                  const SizedBox(width: RevericSpacing.lg),
                  Expanded(child: watermarkField),
                ],
              );
            },
          ),
          const SizedBox(height: RevericSpacing.x2l),
          EditingExportField(
            label: context.t(LocaleKeys.editingRoleSubtitle),
            detail: context.t(
              subtitles.value == EditingSubtitles.srt
                  ? LocaleKeys.editingExportSubtitlesSrt
                  : LocaleKeys.editingExportSubtitles,
              namedArgs: {'count': '$textCount'},
            ),
            child: RevericSegmentedControl<String>(
              selected: subtitles.value,
              height: _segmentHeight,
              segments: [
                RevericSegment(
                  value: EditingSubtitles.burn,
                  label: context.t(LocaleKeys.editingSubtitlesBurn),
                ),
                if (onExportNode == null)
                  RevericSegment(
                    value: EditingSubtitles.srt,
                    label: context.t(LocaleKeys.editingSubtitlesSrt),
                  ),
                RevericSegment(
                  value: EditingSubtitles.none,
                  label: context.t(LocaleKeys.editingSubtitlesNone),
                ),
              ],
              onChanged: (v) => subtitles.value = v,
            ),
          ),
          if (hidden.isNotEmpty) ...[
            const SizedBox(height: RevericSpacing.x2l),
            _ExportNotice(
              icon: RevericIcons.visibility_off,
              text: context.t(
                LocaleKeys.editingExportHidden,
                namedArgs: {
                  'tracks': hidden
                      .map(
                        (t) =>
                            '${editingTrackName(context, t)} ${editingTrackCode(t)}',
                      )
                      .join('、'),
                },
              ),
              warning: true,
            ),
          ],
        ],
      ),
      _Phase.running => _ExportRunningBody(
        stage: stage.value,
        progress: progress.value,
      ),
      _Phase.ready => switch (failure()) {
        final message? => EditingExportStatusCard(
          icon: RevericIcons.warning_circle,
          color: colors.warningText,
          title: message,
        ),
        null => EditingExportStatusCard(
          icon: RevericIcons.check_circle,
          color: colors.success,
          title: context.t(LocaleKeys.editingReady),
          detail: '${outputName()} · $spec',
        ),
      },
      _Phase.added => EditingExportStatusCard(
        icon: RevericIcons.check_circle,
        color: colors.success,
        title: context.t(LocaleKeys.editingNodeExported),
        detail: '${outputName()} · $spec',
      ),
      _Phase.saved =>
        savedPath.value == null
            ? EditingExportStatusCard(
                icon: RevericIcons.check_circle,
                color: colors.success,
                title: context.t(
                  LocaleKeys.editingExported,
                  namedArgs: {'name': outputName()},
                ),
                detail: spec,
              )
            : EditingExportStatusCard(
                icon: RevericIcons.check_circle,
                color: colors.success,
                title: context.t(
                  LocaleKeys.editingExported,
                  namedArgs: {'name': p.basename(savedPath.value ?? '')},
                ),
                detail: spec,
                extra: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(
                      savedPath.value!,
                      style: typo.mono.copyWith(color: colors.textMuted),
                    ),
                    if (subtitles.value == EditingSubtitles.srt) ...[
                      const SizedBox(height: RevericSpacing.xxs),
                      Text(
                        context.t(
                          LocaleKeys.editingExportedSrt,
                          namedArgs: {
                            'name': p.basename(
                              p.setExtension(savedPath.value ?? '', '.srt'),
                            ),
                          },
                        ),
                        style: typo.uiTiny.copyWith(color: colors.textMuted),
                      ),
                    ],
                  ],
                ),
              ),
    };

    final running = phase.value == _Phase.running;
    final header = EditingExportHeader(
      title: context.t(
        LocaleKeys.editingExportTitle,
        namedArgs: {'episode': title},
      ),
      subtitle: context.t(LocaleKeys.editingExportByTimeline),
      onClose: running || saving.value ? null : () => Navigator.pop(context),
    );
    final footer = Row(
      children: [
        Expanded(
          child: running
              ? Text(
                  context.t(LocaleKeys.editingExporting),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typo.uiSmall.copyWith(color: colors.textMuted),
                )
              : const SizedBox.shrink(),
        ),
        ...switch (phase.value) {
          _Phase.form => [
            RevericButton.secondary(
              label: context.t(LocaleKeys.commonCancel),
              onPressed: () => Navigator.pop(context),
            ),
            const SizedBox(width: RevericSpacing.sm),
            RevericButton.primary(
              icon: RevericIcons.download_simple,
              label: context.t(
                onExportNode == null
                    ? LocaleKeys.commonExport
                    : LocaleKeys.editingExportNode,
              ),
              onPressed: document.totalFrames == 0 ? null : start,
            ),
          ],
          _Phase.running => [
            RevericButton.secondary(
              label: context.t(LocaleKeys.editingCancelExport),
              onPressed: () => token.value.cancel(),
            ),
          ],
          _Phase.ready => [
            RevericButton.secondary(
              label: context.t(LocaleKeys.commonClose),
              onPressed: saving.value ? null : () => Navigator.pop(context),
            ),
            if (output.value != null) ...[
              const SizedBox(width: RevericSpacing.sm),
              RevericButton.primary(
                icon: touch
                    ? RevericIcons.share_outlined
                    : RevericIcons.download_simple,
                label: context.t(
                  onExportNode != null
                      ? LocaleKeys.commonRetry
                      : touch
                      ? LocaleKeys.commonShare
                      : LocaleKeys.commonSave,
                ),
                loading: saving.value,
                onPressed: saving.value ? null : retrySave,
              ),
            ] else ...[
              const SizedBox(width: RevericSpacing.sm),
              RevericButton.primary(
                label: context.t(LocaleKeys.commonRetry),
                onPressed: () => phase.value = _Phase.form,
              ),
            ],
          ],
          _Phase.saved || _Phase.added => [
            RevericButton.primary(
              label: context.t(LocaleKeys.commonDone),
              onPressed: () => Navigator.pop(context),
            ),
          ],
        },
      ],
    );

    return EditingExportShell(
      touch: touch,
      canClose: !running && !saving.value,
      header: header,
      body: body,
      footer: footer,
    );
  }
}

/// 打开导出弹窗。
Future<void> showEditingExport(
  BuildContext context, {
  required EditingRenderer renderer,
  required EditingDocument document,
  required String title,
  required EditingPlatform platform,
  EditingDeliver? deliverExport,
  Future<void> Function(File file, String name)? onExportNode,
}) => platform.presentExport(
  context,
  (_) => onExportNode != null || renderer is! EditingRenderService
      ? EditingExportDialog(
          renderer: renderer,
          document: document,
          title: title,
          deliverExport: deliverExport ?? platform.deliverExport,
          touch: platform.presentPanel != null,
          onExportNode: onExportNode,
        )
      : EditingProjectDelivery(
          renderer: renderer,
          document: document,
          title: title,
          platform: platform,
          movie: (picker) => EditingExportDialog(
            renderer: renderer,
            document: document,
            title: title,
            deliverExport: deliverExport ?? platform.deliverExport,
            touch: platform.presentPanel != null,
            formatPicker: picker,
          ),
        ),
);

/// 剪辑导出桌面弹窗与移动弹层的统一外壳。
class EditingExportShell extends StatelessWidget {
  const EditingExportShell({
    super.key,
    required this.touch,
    required this.canClose,
    required this.header,
    required this.body,
    required this.footer,
  });

  final bool touch;
  final bool canClose;
  final Widget header;
  final Widget body;
  final Widget footer;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return PopScope(
      canPop: canClose,
      child: touch
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    RevericSpacing.x2l,
                    RevericSpacing.md,
                    RevericSpacing.sm,
                    RevericSpacing.md,
                  ),
                  child: header,
                ),
                Divider(
                  height: RevericSizes.dividerThickness,
                  color: colors.borderSubtle,
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(RevericSpacing.x2l),
                    child: body,
                  ),
                ),
                Divider(
                  height: RevericSizes.dividerThickness,
                  color: colors.borderSubtle,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: RevericSpacing.x2l,
                    vertical: RevericSpacing.md,
                  ),
                  child: footer,
                ),
              ],
            )
          : RevericDialog.panel(
              width: _dialogWidth,
              title: header,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Divider(
                    height: RevericSizes.dividerThickness,
                    color: colors.borderSubtle,
                  ),
                  const SizedBox(height: RevericSpacing.x2l),
                  Flexible(child: SingleChildScrollView(child: body)),
                  const SizedBox(height: RevericSpacing.x2l),
                  Divider(
                    height: RevericSizes.dividerThickness,
                    color: colors.borderSubtle,
                  ),
                  const SizedBox(height: RevericSpacing.lg),
                  footer,
                ],
              ),
            ),
    );
  }
}

/// 剪辑导出弹窗顶栏：标题与副标题纵向分层，右侧关闭按钮与底栏主按钮右缘对齐。
class EditingExportHeader extends StatelessWidget {
  const EditingExportHeader({
    super.key,
    required this.title,
    this.subtitle,
    required this.onClose,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: typo.uiSemibold.copyWith(
                  fontSize: typo.body.fontSize,
                  color: colors.textPrimary,
                ),
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typo.uiSmall.copyWith(color: colors.textMuted),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: RevericSpacing.sm),
        RevericIconButton(
          icon: RevericIcons.close,
          tooltip: context.t(LocaleKeys.commonClose),
          onPressed: onClose,
        ),
      ],
    );
  }
}

/// 顶部只读规格摘要条，展示画面与音轨基础信息。
class EditingExportSummary extends StatelessWidget {
  const EditingExportSummary({super.key, required this.spec, this.detail});

  final String spec;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.lg,
        vertical: RevericSpacing.md,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(RevericRadius.large),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              RevericIcon(
                RevericIcons.movie_outlined,
                size: 14,
                color: colors.textMuted,
              ),
              const SizedBox(width: RevericSpacing.sm),
              Expanded(
                child: Text(
                  spec,
                  style: typo.uiSmallSemibold.copyWith(
                    color: colors.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          if (detail != null && detail!.isNotEmpty) ...[
            const SizedBox(height: RevericSpacing.xs),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: RevericIcon(
                    RevericIcons.waveform,
                    size: 13,
                    color: colors.textMuted,
                  ),
                ),
                const SizedBox(width: RevericSpacing.sm),
                Expanded(
                  child: Text(
                    detail!,
                    style: typo.uiTiny.copyWith(color: colors.textMuted),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 表单字段块：顶部标签与右对齐规格说明，下方放置等高控件及可选辅助提示。
class EditingExportField extends StatelessWidget {
  const EditingExportField({
    super.key,
    required this.label,
    required this.child,
    this.detail,
    this.helper,
  });

  final String label;
  final Widget child;
  final String? detail;
  final String? helper;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              label,
              style: typo.uiSmallSemibold.copyWith(color: colors.textSecondary),
            ),
            if (detail != null && detail!.isNotEmpty) ...[
              const SizedBox(width: RevericSpacing.sm),
              Expanded(
                child: Text(
                  detail!,
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typo.uiTiny.copyWith(color: colors.textMuted),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: RevericSpacing.xs),
        child,
        if (helper != null && helper!.isNotEmpty) ...[
          const SizedBox(height: RevericSpacing.xxs),
          Text(helper!, style: typo.uiTiny.copyWith(color: colors.textMuted)),
        ],
      ],
    );
  }
}

/// 胶囊圆角线性进度条。
class EditingExportProgressBar extends StatelessWidget {
  const EditingExportProgressBar({super.key, required this.value});

  final double value;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(RevericRadius.capsule),
      child: LinearProgressIndicator(
        value: value,
        minHeight: 6,
        backgroundColor: colors.borderSubtle,
        color: colors.accent,
      ),
    );
  }
}

/// 导出就绪、成功或失败时的状态卡片。
class EditingExportStatusCard extends StatelessWidget {
  const EditingExportStatusCard({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    this.detail,
    this.extra,
  });

  final String icon;
  final Color color;
  final String title;
  final String? detail;
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Container(
      padding: const EdgeInsets.all(RevericSpacing.x2l),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(RevericRadius.large),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(RevericRadius.large),
            ),
            child: RevericIcon(icon, size: 18, color: color),
          ),
          const SizedBox(width: RevericSpacing.lg),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                ),
                if (detail != null && detail!.isNotEmpty) ...[
                  const SizedBox(height: RevericSpacing.xxs),
                  Text(
                    detail!,
                    style: typo.uiSmall.copyWith(
                      color: colors.textMuted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
                if (extra != null) ...[
                  const SizedBox(height: RevericSpacing.sm),
                  extra!,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ExportCodecField extends HookWidget {
  const _ExportCodecField(this.codec);

  final ValueNotifier<String> codec;

  @override
  Widget build(BuildContext context) {
    final selected = useValueListenable(codec);
    return EditingExportField(
      label: context.t(LocaleKeys.editingExportCodec),
      child: RevericSegmentedControl<String>(
        selected: selected,
        height: _segmentHeight,
        segments: const [
          RevericSegment(value: 'h264', label: 'H.264'),
          RevericSegment(value: 'hevc', label: 'HEVC'),
        ],
        onChanged: (value) => codec.value = value,
      ),
    );
  }
}

class _ExportNotice extends StatelessWidget {
  const _ExportNotice({
    required this.icon,
    required this.text,
    this.warning = false,
  });

  final String icon;
  final String text;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.lg,
        vertical: RevericSpacing.md,
      ),
      decoration: BoxDecoration(
        color: warning ? colors.warningBg : colors.surfaceContainer,
        borderRadius: BorderRadius.circular(RevericRadius.large),
        border: warning ? null : Border.all(color: colors.borderSubtle),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: RevericIcon(
              icon,
              size: 14,
              color: warning ? colors.warningText : colors.textMuted,
            ),
          ),
          const SizedBox(width: RevericSpacing.sm),
          Expanded(
            child: Text(
              text,
              style: typo.uiSmall.copyWith(
                color: warning ? colors.warningText : colors.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExportRunningBody extends StatelessWidget {
  const _ExportRunningBody({required this.stage, required this.progress});

  final String stage;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final current = _steps.indexOf(stage == 'done' ? 'validate' : stage);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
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
                      context.t(switch (stage) {
                        'verify' => LocaleKeys.editingVerifying,
                        'assemble' => LocaleKeys.editingAssembling,
                        'validate' || 'done' => LocaleKeys.editingValidating,
                        _ => LocaleKeys.editingRendering,
                      }),
                      style: typo.uiSemibold.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: RevericSpacing.sm),
                  Text(
                    '${(progress * 100).floor()}%',
                    style: typo.mono.copyWith(
                      color: colors.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: RevericSpacing.md),
              EditingExportProgressBar(value: progress),
              const SizedBox(height: RevericSpacing.x2l),
              for (final (i, step) in _steps.indexed) ...[
                if (i > 0) const SizedBox(height: RevericSpacing.sm),
                Row(
                  children: [
                    RevericIcon(
                      i < current
                          ? RevericIcons.check_circle
                          : i == current
                          ? RevericIcons.circle_notch
                          : RevericIcons.circle_outlined,
                      size: 14,
                      color: i < current
                          ? colors.success
                          : i == current
                          ? colors.accentAmber
                          : colors.textSubtle,
                    ),
                    const SizedBox(width: RevericSpacing.sm),
                    Text(
                      context.t(switch (step) {
                        'verify' => LocaleKeys.editingStepVerify,
                        'render' => LocaleKeys.editingStepRender,
                        'assemble' => LocaleKeys.editingStepAssemble,
                        _ => LocaleKeys.editingStepValidate,
                      }),
                      style:
                          (i == current ? typo.uiSmallSemibold : typo.uiSmall)
                              .copyWith(
                                color: i == current
                                    ? colors.textPrimary
                                    : i < current
                                    ? colors.textSecondary
                                    : colors.textSubtle,
                              ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: RevericSpacing.lg),
        _ExportNotice(
          icon: RevericIcons.info_outline,
          text: context.t(LocaleKeys.editingExportLocal),
        ),
      ],
    );
  }
}
