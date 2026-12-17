// 职责: 在共享导演台属性栏里增删局部灯并编辑选中灯的照射参数。
// 关联文件:
//   lib/shared/widgets/director/inspector/lighting.dart
//   lib/shared/widgets/director/inspector/controls.dart
//   lib/shared/models/director/document.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_button.dart';
import '../../../components/reveric_icon_button.dart';
import '../../../components/reveric_select.dart';
import '../../../models/director/document.dart';
import '../../../models/director/properties.dart';
import '../../../services/director/session.dart';
import '../../../theme/theme.dart';
import '../panels/common.dart';
import '../strings.dart';
import 'controls.dart';

class LocalLightsInspector extends HookWidget {
  const LocalLightsInspector({
    super.key,
    required this.session,
    required this.lights,
  });

  final DirectorSession session;
  final List<Json> lights;

  @override
  Widget build(BuildContext context) {
    final selection = useState(0);
    final index = lights.isEmpty
        ? 0
        : selection.value.clamp(0, lights.length - 1);
    final current = lights.isEmpty ? null : lights[index];
    final editable = !session.readOnly && !session.playing;
    final canSwitch = !session.hasPendingInput && !session.playing;

    void add(String kind) {
      session.attempt(() {
        session.history.execute((j) {
          final list = (j['lighting']['lights'] ??= <Json>[]) as List;
          list.add({
            'kind': kind,
            'position': [0, 3, 1],
            'color': '#FFFFFF',
            'intensity': 30,
            'range': 10,
            if (kind == 'spot') ...{
              'direction': [0, -1, 0],
              'angle': 30,
            },
          });
        });
        selection.value = lights.length;
      });
    }

    void set(String field, Object value) => session.history.execute(
      (j) => j['lighting']['lights'][index][field] = value,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!session.readOnly)
          Wrap(
            spacing: RevericSpacing.xs,
            runSpacing: RevericSpacing.xs,
            children: [
              for (final kind in ['point', 'spot'])
                RevericButton.secondary(
                  key: ValueKey('director-add-light:$kind'),
                  icon: RevericIcons.add,
                  label: tr(context, 'light_$kind'),
                  size: RevericButtonSize.compact,
                  onPressed: canSwitch && lights.length < maxLocalLights
                      ? () => add(kind)
                      : null,
                ),
            ],
          ),
        if (current != null) ...[
          const SizedBox(height: RevericSpacing.sm),
          Row(
            children: [
              Expanded(
                child: RevericSelect<int>(
                  value: index,
                  enabled: canSwitch,
                  compact: true,
                  items: [
                    for (final (i, light) in lights.indexed)
                      RevericSelectItem(
                        value: i,
                        label:
                            '${tr(context, 'light_${light['kind']}')} ${i + 1}',
                        color: hexColor(light['color']),
                      ),
                  ],
                  onChanged: (value) => selection.value = value,
                ),
              ),
              if (!session.readOnly)
                RevericIconButton(
                  key: const ValueKey('director-remove-light'),
                  tooltip: tr(context, 'delete'),
                  icon: RevericIcons.delete_outline,
                  onPressed: canSwitch
                      ? () => session.attempt(
                          () => session.history.execute(
                            (j) => j['lighting']['lights'].removeAt(index),
                          ),
                        )
                      : null,
                ),
            ],
          ),
          const SizedBox(height: RevericSpacing.sm),
          for (final field in [
            'position',
            if (current['kind'] == 'spot') 'direction',
          ])
            LabeledField(
              key: ValueKey((index, field)),
              label: tr(
                context,
                field == 'position' ? field : 'light_direction',
              ),
              child: XyzInput(
                session: session,
                fieldKey: 'light:$index:$field',
                values: [
                  for (final value in current[field]) (value as num).toDouble(),
                ],
                enabled: List.filled(3, editable),
                onCommit: (axis, value) =>
                    set(field, [...current[field] as List]..[axis] = value),
              ),
            ),
          for (final field in [
            'color',
            'intensity',
            'range',
            if (current['kind'] == 'spot') 'angle',
          ])
            LabeledField(
              key: ValueKey((index, field)),
              label: tr(context, field == 'color' ? field : 'light_$field'),
              child: CommitField(
                session: session,
                fieldKey: ValueKey('director-field:light:$index:$field'),
                numeric: field != 'color',
                value: current[field].toString(),
                enabled: editable,
                onCommit: (text) {
                  final value = field == 'color'
                      ? text.toUpperCase()
                      : double.tryParse(text);
                  return value != null &&
                      commitEdit(session, () => set(field, value));
                },
              ),
            ),
        ],
      ],
    );
  }
}
