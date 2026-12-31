// 职责: 确认导演台静帧机位或整段切镜，并选择 Bob 的渲染质量与静帧背景。
// 关联文件:
//   lib/shared/widgets/screenplay/director_export.dart
//   lib/shared/widgets/director/strings.dart
//   lib/shared/models/director/document.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/form.md
//   .agents/rules/design-system.md
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/reveric_button.dart';
import '../../components/reveric_checkbox.dart';
import '../../components/reveric_dialog.dart';
import '../../components/reveric_segmented_control.dart';
import '../../form/form.dart';
import '../../models/director/document.dart';
import '../../models/production/settings.dart';
import '../../theme/theme.dart';
import 'strings.dart';

enum _RenderField implements FieldSchema {
  resolution,
  samples,
  fast,
  transparent;

  @override
  List<Validator<dynamic>>? get validators => null;
}

class BobRenderDialog extends HookWidget {
  const BobRenderDialog({
    super.key,
    required this.document,
    required this.frame,
    required this.cameraId,
  });

  final DirectorDocument document;
  final int? frame;
  final String? cameraId;

  @override
  Widget build(BuildContext context) {
    final typo = RevericTheme.typographyOf(context);
    final colors = RevericTheme.colorsOf(context);
    final form = useForm<_RenderField>(
      initialValues: const {
        _RenderField.resolution: '1080p',
        _RenderField.samples: 10,
        _RenderField.fast: false,
        _RenderField.transparent: false,
      },
    );

    final stillFrame = frame;
    final video = stillFrame == null;
    final fast = form.getValue<bool>(_RenderField.fast)!;
    final hint = fast
        ? 'bob_fast_hint'
        : (video ? 'bob_video_hint' : 'bob_hint');
    return RevericDialog(
      title: tr(context, video ? 'export_bob_video' : 'export_bob'),
      content: HookedForm(
        form: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              stillFrame == null
                  ? trArgs(context, 'bob_video_sequence', {
                      'frames': '${document.durationFrames}',
                      'fps': '${document.fps}',
                    })
                  : trArgs(context, 'bob_frame', {
                      'frame': '$stillFrame',
                      'camera': document.camera(
                        cameraId ?? document.cameraAt(stillFrame),
                      )!['name'],
                    }),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: RevericSpacing.lg),
            Text(tr(context, 'bob_resolution'), style: typo.uiSmallSemibold),
            const SizedBox(height: RevericSpacing.xs),
            HookedFormField<_RenderField, String>(
              fieldHook: _RenderField.resolution,
              builder: (value, onChanged, _) => RevericSegmentedControl<String>(
                segments: [
                  for (final resolution in const ['1080p', '2160p'])
                    RevericSegment(
                      value: resolution,
                      label: ProductionSettings.resolutionLabel(resolution),
                    ),
                ],
                selected: value!,
                onChanged: onChanged!,
              ),
            ),
            const SizedBox(height: RevericSpacing.lg),
            for (final (field, label) in [
              (_RenderField.fast, 'bob_fast'),
              if (!video) (_RenderField.transparent, 'bob_transparent'),
            ])
              HookedFormField<_RenderField, bool>(
                fieldHook: field,
                notifyOnChange: field == _RenderField.fast,
                builder: (value, onChanged, _) => MergeSemantics(
                  child: InkWell(
                    canRequestFocus: false,
                    onTap: () => onChanged!(!value),
                    child: Row(
                      children: [
                        Expanded(child: Text(tr(context, label))),
                        RevericCheckbox(value: value!, onChanged: onChanged),
                      ],
                    ),
                  ),
                ),
              ),
            Visibility(
              visible: !fast,
              maintainState: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: RevericSpacing.sm),
                  Text(tr(context, 'bob_samples'), style: typo.uiSmallSemibold),
                  const SizedBox(height: RevericSpacing.xs),
                  HookedFormField<_RenderField, int>(
                    fieldHook: _RenderField.samples,
                    builder: (value, onChanged, _) =>
                        RevericSegmentedControl<int>(
                          segments: [
                            for (final samples in const [4, 10, 32, 64])
                              RevericSegment(value: samples, label: '$samples'),
                          ],
                          selected: value!,
                          onChanged: onChanged!,
                        ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: RevericSpacing.sm),
            Text(
              tr(context, hint),
              style: typo.uiSmall.copyWith(color: colors.textMuted),
            ),
          ],
        ),
      ),
      actions: [
        RevericButton.secondary(
          label: tr(context, 'cancel'),
          onPressed: () => Navigator.pop(context),
        ),
        RevericButton.primary(
          label: tr(context, 'bob_render'),
          onPressed: () {
            if (!form.validate()) {
              return;
            }
            Navigator.pop(context, (
              resolution: form.getValue<String>(_RenderField.resolution)!,
              samples: form.getValue<int>(_RenderField.samples)!,
              fast: fast,
              transparent:
                  !video && form.getValue<bool>(_RenderField.transparent)!,
            ));
          },
        ),
      ],
    );
  }
}
