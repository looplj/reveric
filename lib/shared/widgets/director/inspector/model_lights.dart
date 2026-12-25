// 职责: 编辑本机道具每盏内置灯的实例颜色和强度，支持逐灯恢复模型原值。
// 关联文件:
//   lib/shared/widgets/director/inspector/object.dart
//   lib/shared/services/director/session.dart
//   lib/shared/models/director/document.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules: .agents/rules/hooks.md、.agents/rules/form.md、.agents/rules/design-system.md
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_button.dart';
import '../../../components/reveric_select.dart';
import '../../../models/director/document.dart';
import '../../../services/director/session.dart';
import '../../../theme/theme.dart';
import '../panels/common.dart';
import '../strings.dart';
import 'controls.dart';

class ModelLightsInspector extends HookWidget {
  const ModelLightsInspector({
    super.key,
    required this.session,
    required this.prop,
  });

  final DirectorSession session;
  final Json prop;

  @override
  Widget build(BuildContext context) {
    final selection = useState(0);
    final geometry = prop['geometry_key'];
    final lights = useValueListenable(session.modelLightDefaults)[geometry];
    final overrides = (prop['model_lights']?['overrides'] as List? ?? const [])
        .cast<Json>();
    if (lights == null || lights.isEmpty && overrides.isEmpty) {
      return const SizedBox.shrink();
    }
    final editable = !session.readOnly && !session.playing;
    final canSwitch = !session.hasPendingInput && !session.playing;
    final index = lights.isEmpty
        ? 0
        : selection.value.clamp(0, lights.length - 1);
    final missing = overrides.any((e) => e['index'] >= lights.length);
    final byIndex = <int, Json>{
      for (final entry in overrides) entry['index']: entry,
    };
    final current = byIndex[index];

    void edit([String? field, Object? value]) => session.history.execute((j) {
      final item = (j['objects'] as List).firstWhere(
        (o) => o['id'] == prop['id'],
      );
      if (item['geometry_key'] != geometry) {
        invalid('model_lights', 'invalid_reference');
      }
      final entries = (item['model_lights']?['overrides'] as List? ?? <Json>[])
          .cast<Json>();
      if (field == null) {
        entries.removeWhere(
          (e) => missing ? e['index'] >= lights.length : e['index'] == index,
        );
      } else {
        final entry = entries.where((e) => e['index'] == index).firstOrNull;
        if (entry == null) {
          entries.add({'index': index, field: value});
        } else {
          entry[field] = value;
        }
      }
      if (entries.isEmpty) {
        item.remove('model_lights');
      } else {
        item['model_lights'] = {'geometry_key': geometry, 'overrides': entries};
      }
    });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(tr(context, 'model_lights')),
        if (missing)
          Text(
            tr(context, 'model_light_missing'),
            style: RevericTheme.typographyOf(context).uiSmall,
          )
        else ...[
          RevericSelect<int>(
            value: index,
            compact: true,
            enabled: canSwitch,
            items: [
              for (final (i, light) in lights.indexed)
                RevericSelectItem(
                  value: i,
                  label:
                      '${tr(context, 'light_${light.kind}')} ${i + 1} ${light.name}'
                          .trim(),
                  color: hexColor(byIndex[i]?['color'] ?? light.color),
                ),
            ],
            onChanged: (value) => selection.value = value,
          ),
          const SizedBox(height: RevericSpacing.sm),
          for (final field in ['color', 'intensity'])
            LabeledField(
              key: ValueKey((index, field)),
              label: tr(
                context,
                field == 'color' ? field : 'model_light_intensity',
              ),
              child: CommitField(
                fieldKey: ValueKey('director-field:model-light:$index:$field'),
                session: session,
                enabled: editable,
                numeric: field == 'intensity',
                value:
                    (current?[field] ??
                            (field == 'color'
                                ? lights[index].color
                                : lights[index].intensity))
                        .toString(),
                onCommit: (text) {
                  final value = field == 'color'
                      ? text.toUpperCase()
                      : double.tryParse(text);
                  return value != null &&
                      commitEdit(session, () => edit(field, value));
                },
              ),
            ),
        ],
        if (!session.readOnly)
          RevericButton.text(
            key: const ValueKey('director-reset-model-light'),
            label: tr(context, 'reset'),
            size: RevericButtonSize.compact,
            onPressed: canSwitch && (current != null || missing)
                ? () => session.attempt(() => edit())
                : null,
          ),
      ],
    );
  }
}
