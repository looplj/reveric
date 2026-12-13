// 职责: 编辑单个工作流的输入、最终输出和种子策略，手动覆盖可逐项恢复为自动识别。
// 关联文件:
//   lib/shared/widgets/settings/comfy_models.dart
//   lib/shared/services/ai/comfy_graph.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/provider.json
//   assets/translations/zh-CN/provider.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/form.md
//   .agents/rules/design-system.md
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/reveric_button.dart';
import '../../components/reveric_select.dart';
import '../../form/form.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/comfy_workflow.dart';
import '../../services/ai/comfy_graph.dart';
import '../../theme/theme.dart';

enum _Field implements FieldSchema {
  overrides,
  mode,
  seed,
  fps;

  @override
  List<Validator<dynamic>>? get validators => null;
}

const _sideBySideMinWidth = 440.0;
const _labelWidth = 120.0;

const _labels = {
  'output': LocaleKeys.providerComfyOutput,
  'prompt': LocaleKeys.providerComfyPrompt,
  'ratio': LocaleKeys.providerComfyRatio,
  'width': LocaleKeys.providerComfyWidth,
  'height': LocaleKeys.providerComfyHeight,
  'duration': LocaleKeys.providerComfyDuration,
  'audio': LocaleKeys.providerComfyGenerateAudio,
  'promptExtend': LocaleKeys.providerComfyExtend,
  'frames': LocaleKeys.providerComfyFrames,
  'reference_image': LocaleKeys.providerComfyImage,
  'reference_video': LocaleKeys.providerComfyVideo,
  'reference_audio': LocaleKeys.providerComfyAudio,
  'first_frame': LocaleKeys.providerComfyFirst,
  'last_frame': LocaleKeys.providerComfyLast,
  'middle_frame': LocaleKeys.providerComfyMiddle,
};

class ComfyMapping extends HookWidget {
  const ComfyMapping({
    super.key,
    required this.graph,
    required this.previous,
    required this.onSave,
    this.onCancel,
  });
  final ComfyGraph graph;
  final ComfyWorkflow? previous;
  final Future<void> Function(ComfyWorkflow) onSave;
  final VoidCallback? onCancel;
  @override
  Widget build(BuildContext context) {
    final workflow = graph.inferred;
    final fields = useMemoized(() => graph.fields, [graph]);
    final form = useForm<_Field>(
      initialValues: {
        _Field.overrides: <String, String>{
          for (final e
              in previous?.overrides.entries ??
                  const <MapEntry<String, String>>[])
            if (fields.containsKey(e.key) &&
                (e.value.isEmpty || fields[e.key]!.containsKey(e.value)))
              e.key: e.value,
        },
        _Field.mode: previous?.seedMode ?? workflow.seedMode,
        _Field.seed: previous?.fixedSeed?.toString() ?? '',
        _Field.fps: (previous?.fps ?? workflow.fps)?.toString() ?? '',
      },
      keys: [graph, previous],
    );
    final busy = useState(false);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    String label(String key) {
      final parts = key.split('.');
      final name = context.t(_labels[parts.first]!);
      return parts.length == 1 ||
              key.startsWith('first_') ||
              key.startsWith('last_')
          ? name
          : '$name ${int.parse(parts.last) + 1}';
    }

    Future<void> submit() async {
      if (busy.value || !form.validate()) {
        return;
      }
      final changes = form.getValue<Map<String, String>>(_Field.overrides)!;
      final seed = int.tryParse(form.getValue<String>(_Field.seed) ?? '');
      final mode = form.getValue<String>(_Field.mode)!;
      final fps = double.tryParse(form.getValue<String>(_Field.fps) ?? '');
      final value = workflow.configure(
        changes,
        mode: mode,
        seed: seed,
        frameRate: fps,
      );
      if (!graph.accepts(value) ||
          value.bindings.containsKey('frames') &&
              (fps == null || !fps.isFinite || fps <= 0)) {
        form.setError(
          _Field.overrides,
          context.t(LocaleKeys.providerComfyInvalid),
        );
        return;
      }
      busy.value = true;
      try {
        await onSave(value);
      } finally {
        if (context.mounted) {
          busy.value = false;
        }
      }
    }

    return HookedForm(
      form: form,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= _sideBySideMinWidth;
          // 宽屏时标签与控件同行，标签按控件高度居中，控件下方的错误提示不影响对齐。
          Widget field(String text, Widget Function(String? label) control) {
            if (!wide) {
              return control(text);
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: _labelWidth,
                  height: RevericSizes.fieldHeight,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: typo.uiSmallSemibold.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: RevericSpacing.md),
                Expanded(child: control(null)),
              ],
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.t(LocaleKeys.providerComfyHint),
                style: typo.uiSmall.copyWith(color: colors.textMuted),
              ),
              HookedFormField<_Field, Map<String, String>>(
                fieldHook: _Field.overrides,
                notifyOnChange: true,
                builder: (value, onChanged, error) {
                  final changes = value ?? const <String, String>{};
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final e in fields.entries) ...[
                        const SizedBox(height: RevericSpacing.md),
                        field(label(e.key), (text) {
                          final detected = workflow.automatic[e.key];
                          // 选回自动识别的节点即移除覆盖，工作流更新后跟随重新识别的结果。
                          return RevericSelect<String>(
                            label: text,
                            value: changes[e.key] ?? detected ?? '',
                            items: [
                              if (e.key != 'output')
                                RevericSelectItem(
                                  value: '',
                                  label: context.t(
                                    LocaleKeys.providerComfyOriginal,
                                  ),
                                ),
                              for (final option in e.value.entries)
                                RevericSelectItem(
                                  value: option.key,
                                  label: option.value,
                                  subtitle: option.key == detected
                                      ? context.t(LocaleKeys.providerComfyAuto)
                                      : null,
                                ),
                            ],
                            onChanged: (target) {
                              final next = {...changes};
                              if (target == (detected ?? '')) {
                                next.remove(e.key);
                              } else {
                                next[e.key] = target;
                              }
                              onChanged?.call(next);
                            },
                          );
                        }),
                      ],
                      if (error != null) ...[
                        const SizedBox(height: RevericSpacing.xs),
                        Text(
                          error,
                          style: typo.uiSmall.copyWith(
                            color: colors.warningText,
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
              if (workflow.video && fields.containsKey('frames')) ...[
                const SizedBox(height: RevericSpacing.md),
                field(
                  context.t(LocaleKeys.providerComfyFps),
                  (text) => HookedTextFormField<_Field>(
                    fieldHook: _Field.fps,
                    label: text,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                  ),
                ),
              ],
              if (workflow.seeds.isNotEmpty) ...[
                const SizedBox(height: RevericSpacing.md),
                field(
                  context.t(LocaleKeys.providerComfySeed),
                  (text) => HookedFormField<_Field, String>(
                    fieldHook: _Field.mode,
                    notifyOnChange: true,
                    builder: (value, onChanged, _) => RevericSelect<String>(
                      label: text,
                      value: value,
                      items: [
                        RevericSelectItem(
                          value: 'random',
                          label: context.t(LocaleKeys.providerComfyRandom),
                        ),
                        RevericSelectItem(
                          value: 'original',
                          label: context.t(LocaleKeys.providerComfyOriginal),
                        ),
                        RevericSelectItem(
                          value: 'fixed',
                          label: context.t(LocaleKeys.providerComfyFixed),
                        ),
                      ],
                      onChanged: (v) => onChanged?.call(v),
                    ),
                  ),
                ),
                if (form.getValue<String>(_Field.mode) == 'fixed') ...[
                  const SizedBox(height: RevericSpacing.md),
                  field(
                    context.t(LocaleKeys.providerComfyFixed),
                    (text) => HookedTextFormField<_Field>(
                      fieldHook: _Field.seed,
                      label: text,
                      keyboardType: TextInputType.number,
                    ),
                  ),
                ],
              ],
              const SizedBox(height: RevericSpacing.lg),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  RevericButton.text(
                    label: context.t(LocaleKeys.commonCancel),
                    onPressed: busy.value ? null : onCancel,
                  ),
                  const SizedBox(width: RevericSpacing.sm),
                  RevericButton.primary(
                    label: context.t(LocaleKeys.commonSave),
                    loading: busy.value,
                    onPressed: submit,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
