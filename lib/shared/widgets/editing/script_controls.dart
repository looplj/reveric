// 职责: 按脚本声明显示共享剪辑属性控件，每次操作只提交一个参数。
// 关联文件:
//   lib/shared/widgets/editing/inspector.dart
//   lib/shared/services/editing/compose_sources.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules: .agents/rules/hooks.md
import 'package:collection/collection.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import '../../logger/app_logger.dart';
import 'package:material_ui/material_ui.dart';
import '../../components/reveric_button.dart';
import '../../components/reveric_checkbox.dart';
import '../../components/reveric_text_field.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/editing/document.dart';
import '../../services/compose/library.dart';
import '../../services/editing/compose_sources.dart';
import '../../theme/theme.dart';
import 'support.dart';

final _log = AppLogger.forModule('EditingScriptControls');

class EditingScriptControls extends HookWidget {
  const EditingScriptControls({
    super.key,
    required this.workId,
    required this.binding,
    required this.onCommit,
  });
  final String workId;
  final EditingComposeRef binding;
  final ValueChanged<EditingComposeRef>? onCommit;

  @override
  Widget build(BuildContext context) {
    final id = binding.composeId;
    final revision = binding.revision;
    final library = useMemoized(() => ComposeLibrary(workId), [workId]);
    final changes = useMemoized(
      () => revision == null
          ? library.publications.where((key) => key == id).map((_) => Object())
          : null,
      [library, id, revision],
    );
    final change = useStream(changes).data;
    final result = useFuture(
      useMemoized(() => EditingScripts(library).read(binding), [
        library,
        id,
        revision,
        change,
      ]),
      preserveState: false,
    );
    useEffect(() {
      if (result.hasError) {
        _log.error(
          'Script load failed id=$id revision=$revision',
          error: result.error,
          stackTrace: result.stackTrace,
        );
      }
      return null;
    }, [id, revision, result.error]);
    final script = result.data;
    final style = RevericTheme.typographyOf(context).uiSmall;
    if (script == null) {
      return Text(
        result.hasError ? context.t(LocaleKeys.commonLoadFailed) : 'Compose',
        style: style,
      );
    }
    final parameters = script.config.parameters;
    void commit(EditingComposeRef next) => editingRun(context, () {
      script.validate(next, script.config.role);
      onCommit!(next);
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${script.name} · v${script.revision}',
                style: style,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            RevericCheckbox(
              value: binding.enabled,
              semanticLabel: script.name,
              onChanged: onCommit == null
                  ? null
                  : (enabled) => commit(binding.copyWith(enabled: enabled)),
            ),
          ],
        ),
        if (onCommit != null)
          Align(
            alignment: Alignment.centerLeft,
            child: RevericButton.text(
              label: context.t(
                revision == null
                    ? LocaleKeys.editingPinScript
                    : LocaleKeys.editingFollowScript,
              ),
              size: RevericButtonSize.compact,
              onPressed: () => editingRun(context, () async {
                final next = binding.copyWith(
                  revision: revision == null ? script.revision : null,
                );
                final current = await EditingScripts(library).read(next);
                current.validate(next, script.config.role);
                if (!context.mounted) {
                  return;
                }
                final latest = context.widget as EditingScriptControls;
                if (latest.workId == workId &&
                    (identical(latest.binding, binding) ||
                        const DeepCollectionEquality().equals(
                          latest.binding.toJson(),
                          binding.toJson(),
                        ))) {
                  latest.onCommit?.call(next);
                }
              }),
            ),
          ),
        for (final entry in parameters.schema.entries)
          _Parameter(
            key: ValueKey((id, entry.key, revision)),
            spec: entry.value as Map<String, dynamic>,
            name: entry.key,
            value: binding.params[entry.key] ?? entry.value['default'],
            onCommit:
                onCommit == null || binding.keyframes.containsKey(entry.key)
                ? null
                : (value) => commit(
                    binding.copyWith(
                      params: {...binding.params, entry.key: value},
                    ),
                  ),
          ),
        if (onCommit != null && binding.params.isNotEmpty)
          Align(
            alignment: Alignment.centerRight,
            child: RevericButton.text(
              label: context.t(LocaleKeys.commonReset),
              size: RevericButtonSize.compact,
              onPressed: () => commit(binding.copyWith(params: const {})),
            ),
          ),
      ],
    );
  }
}

class _Parameter extends HookWidget {
  const _Parameter({
    super.key,
    required this.spec,
    required this.name,
    required this.value,
    required this.onCommit,
  });
  final Map<String, dynamic> spec;
  final String name;
  final Object value;
  final ValueChanged<Object>? onCommit;
  @override
  Widget build(BuildContext context) {
    final draft = useState<double?>(null);
    final label = (spec['label'] as String?) ?? name;
    final style = RevericTheme.typographyOf(context).uiSmall;
    final text = useTextEditingController(
      text: value.toString(),
      keys: [value],
    );
    switch (spec['type']) {
      case 'boolean':
        return Row(
          children: [
            Expanded(child: Text(label, style: style)),
            RevericCheckbox(
              value: value as bool,
              onChanged: onCommit,
              semanticLabel: label,
            ),
          ],
        );
      case 'number':
        final v = draft.value ?? (value as num).toDouble();
        final min = (spec['min'] as num).toDouble(),
            max = (spec['max'] as num).toDouble();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$label · ${v.toStringAsFixed(2)}', style: style),
            Slider(
              value: v.clamp(min, max),
              min: min,
              max: max,
              onChanged: onCommit == null ? null : (next) => draft.value = next,
              onChangeEnd: onCommit == null
                  ? null
                  : (next) {
                      draft.value = null;
                      onCommit!(next);
                    },
            ),
          ],
        );
      default:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: RevericSpacing.xs),
          child: RevericTextField(
            controller: text,
            label: label,
            enabled: onCommit != null,
            onSubmitted: (next) {
              if (spec['type'] == 'color' &&
                  !RegExp(
                    r'^#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$',
                  ).hasMatch(next)) {
                text.text = value.toString();
                editingSay(context, context.t(LocaleKeys.editingInvalidEdit));
                return;
              }
              if (next != value) {
                onCommit?.call(next);
              }
            },
          ),
        );
    }
  }
}
