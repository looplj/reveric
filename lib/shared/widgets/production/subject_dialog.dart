// 职责: 在源视频帧选择追踪目标与处理效果，供画布和剪辑共用。
// 关联文件:
//   lib/shared/widgets/production/node_bar.dart
//   lib/shared/services/production/video_tool_orchestrator.dart
//   lib/shared/services/tracking/orchestrator.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/production.json
//   assets/translations/zh-CN/production.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md

import 'dart:async';
import 'dart:math' as math;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/reveric_button.dart';
import '../../components/reveric_dialog.dart';
import '../../components/reveric_select.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../logger/app_logger.dart';
import '../../models/production/media.dart';
import '../../services/production/ffmpeg_runner.dart';
import '../../services/production/video_tool_orchestrator.dart';
import '../../services/tracking/preview.dart';
import '../../theme/theme.dart';

final _log = AppLogger.forModule('SubjectDialog');

Future<SubjectVideo?> showSubjectDialog(
  BuildContext context, {
  required String input,
  required FfmpegRunner ffmpeg,
  bool transparent = false,
}) => showRevericDialog<SubjectVideo>(
  context: context,
  builder: (_) => _SubjectDialog(input, ffmpeg, transparent),
);

class _SubjectDialog extends HookWidget {
  const _SubjectDialog(this.input, this.runner, this.transparent);
  final bool transparent;
  final String input;
  final FfmpegRunner runner;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final effect = useState('cutout');
    final point = useState<Offset?>(null);
    final selected = useState(0);
    final frameCount = useRef<int?>(null);
    final dragging = useState<int?>(null);
    final token = useMemoized(MediaCancellation.new, [input, selected.value]);
    useEffect(
      () =>
          () => unawaited(token.cancel()),
      [token],
    );
    final frame = useFuture(
      useMemoized(
        () => subjectPreview(
          input,
          runner,
          selected.value,
          token,
          knownCount: frameCount.value,
        ),
        [input, runner, selected.value, token],
      ),
      preserveState: false,
    );
    final data = frame.data;
    final mark = point.value;
    return RevericDialog(
      title: context.t(LocaleKeys.productionSubjectTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(context.t(LocaleKeys.productionSubjectPoint), style: typo.ui),
          const SizedBox(height: RevericSpacing.md),
          if (frame.hasError)
            Text(
              context.t(LocaleKeys.productionAssetLoadFailed),
              style: typo.ui.copyWith(color: colors.error),
            )
          else if (data == null)
            const LinearProgressIndicator()
          else ...[
            Center(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = math.min(
                    constraints.maxWidth,
                    MediaQuery.sizeOf(context).height * .42 * data.aspect,
                  );
                  final height = width / data.aspect;
                  return SizedBox(
                    width: width,
                    height: height,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.precise,
                      child: GestureDetector(
                        onTapUp: (tap) {
                          point.value = Offset(
                            (tap.localPosition.dx / width).clamp(0, 1),
                            (tap.localPosition.dy / height).clamp(0, 1),
                          );
                        },
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.memory(data.bytes, fit: BoxFit.fill),
                            if (mark != null)
                              Positioned(
                                left: mark.dx * width - RevericSpacing.md,
                                top: mark.dy * height - RevericSpacing.md,
                                child: IgnorePointer(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: colors.accent,
                                      border: Border.all(
                                        color: colors.onAccent,
                                        width: 2,
                                      ),
                                    ),
                                    child: const SizedBox.square(
                                      dimension: RevericSpacing.md * 2,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            if (data.count > 1)
              Slider(
                value: (dragging.value ?? selected.value).toDouble(),
                max: (data.count - 1).toDouble(),
                label:
                    '${(dragging.value ?? selected.value) + 1} / ${data.count}',
                onChanged: (v) => dragging.value = v.round(),
                onChangeEnd: (v) {
                  dragging.value = null;
                  if (v.round() != selected.value) {
                    frameCount.value = data.count;
                    point.value = null;
                    selected.value = v.round();
                  }
                },
              ),
          ],
          const SizedBox(height: RevericSpacing.md),
          RevericSelect<String>(
            value: effect.value,
            items: [
              for (final item in {
                'cutout': transparent
                    ? LocaleKeys.productionSubjectTransparent
                    : LocaleKeys.productionSubjectCutout,
                'blur': LocaleKeys.productionSubjectBlur,
                'mosaic': LocaleKeys.productionSubjectMosaic,
                'outline': LocaleKeys.productionSubjectOutline,
                'follow': LocaleKeys.productionSubjectFollow,
                'mask': LocaleKeys.productionSubjectMask,
              }.entries)
                RevericSelectItem(
                  value: item.key,
                  label: context.t(item.value),
                ),
            ],
            onChanged: (v) => effect.value = v,
          ),
          const SizedBox(height: RevericSpacing.md),
          Text(
            context.t(LocaleKeys.productionSubjectDownload),
            style: typo.uiSmall.copyWith(color: colors.textMuted),
          ),
        ],
      ),
      actions: [
        RevericButton.text(
          label: context.t(LocaleKeys.commonCancel),
          onPressed: () => Navigator.pop(context),
        ),
        RevericButton.primary(
          label: context.t(LocaleKeys.productionSubjectRun),
          onPressed: mark == null || data == null || dragging.value != null
              ? null
              : () => Navigator.pop(
                  context,
                  SubjectVideo(
                    keys: [
                      {
                        'frame': selected.value,
                        'points': [
                          [mark.dx, mark.dy, 1],
                        ],
                      },
                    ],
                    effect: effect.value,
                  ),
                ),
        ),
      ],
    );
  }
}

typedef SubjectJob<T> =
    Future<T> Function(SubjectVideo operation, MediaCancellation token);

Future<T?> showSubjectProgress<T>(
  BuildContext context,
  SubjectVideo source,
  SubjectJob<T> run,
) => showRevericDialog<T>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _SubjectProgress<T>(source, run),
);

class _SubjectProgress<T> extends HookWidget {
  const _SubjectProgress(this.source, this.run);
  final SubjectVideo source;
  final SubjectJob<T> run;
  @override
  Widget build(BuildContext context) {
    final progress = useState<double?>(null);
    final failed = useState(false);
    final token = useMemoized(MediaCancellation.new);
    useEffect(() {
      Future<void> submit() async {
        try {
          final result = await run(
            SubjectVideo(
              effect: source.effect,
              keys: source.keys,
              progress: (v) {
                if (context.mounted) {
                  progress.value = v;
                }
              },
            ),
            token,
          );
          if (context.mounted) {
            Navigator.pop(context, result);
          }
        } catch (error, stack) {
          if (error is MediaException &&
              error.reason == MediaFailure.cancelled) {
            if (context.mounted) {
              Navigator.pop(context);
            }
            return;
          }
          _log.error(
            'Subject processing failed type=${error.runtimeType}',
            stackTrace: stack,
          );
          if (context.mounted) {
            failed.value = true;
          }
        }
      }

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          unawaited(submit());
        }
      });
      return () => unawaited(token.cancel());
    }, [source, token]);
    return PopScope(
      canPop: failed.value,
      child: RevericDialog(
        title: context.t(LocaleKeys.productionSubjectTitle),
        content: failed.value
            ? Text(context.t(LocaleKeys.productionFailed))
            : LinearProgressIndicator(
                value: progress.value == 1 ? null : progress.value,
              ),
        actions: [
          RevericButton.text(
            label: context.t(
              failed.value ? LocaleKeys.commonClose : LocaleKeys.commonCancel,
            ),
            onPressed: failed.value
                ? () => Navigator.pop(context)
                : token.cancel,
          ),
        ],
      ),
    );
  }
}
