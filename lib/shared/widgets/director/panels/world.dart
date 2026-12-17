// 职责: 从场景侧栏选择整套布景、调节环境并进入画笔模式。
// 关联文件:
//   lib/shared/widgets/director/sidebar.dart
//   lib/shared/widgets/director/brush.dart
//   lib/shared/models/director/document.dart
//   lib/shared/services/director/session.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
// 遵循的 Rules: .agents/rules/hooks.md
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_button.dart';
import '../../../components/reveric_checkbox.dart';
import '../../../components/reveric_select.dart';
import '../../../models/director/document.dart';
import '../../../services/director/session.dart';
import '../../../theme/theme.dart';
import '../strings.dart';
import 'common.dart';

class DirectorWorldPanel extends StatelessWidget {
  const DirectorWorldPanel({
    super.key,
    required this.session,
    required this.inSheet,
    required this.explore,
  });
  final DirectorSession session;
  final bool inSheet;
  final void Function({required bool aerial}) explore;

  @override
  Widget build(BuildContext context) {
    final world = session.history.document.world;
    final colors = RevericTheme.colorsOf(context);
    final help = RevericTheme.typographyOf(
      context,
    ).uiTiny.copyWith(color: colors.textMuted);
    final enabled = !session.readOnly && !session.hasPendingInput;

    void edit(void Function(Json) change) {
      session.attempt(() => session.history.execute(change));
    }

    void set(String key, Object value) => edit((j) => j['world'][key] = value);
    void brush(String kind) {
      if (session.brush == kind) {
        session.setTool('select');
        return;
      }
      session.pause();
      session.setTool('brush:$kind');
      if (inSheet) {
        Navigator.of(context).maybePop();
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PanelTitle(tr(context, 'world_templates')),
        for (final template in worldTemplates)
          PanelRow(
            key: ValueKey('director-world:$template'),
            title: tr(context, 'world_$template'),
            subtitle: tr(context, 'world_${template}_hint'),
            icon: switch (template) {
              'ancient_street' => RevericIcons.home,
              'canal_town' => RevericIcons.landscape,
              _ => RevericIcons.temple_buddhist_outlined,
            },
            selected: world?['template'] == template,
            trailingIcon: world?['template'] == template
                ? RevericIcons.check
                : null,
            onTap: () => edit((j) {
              j['world'] ??= newWorld(template);
              j['world']['template'] = template;
            }),
          ),
        if (world == null)
          Text(tr(context, 'world_empty'), style: help)
        else ...[
          const SizedBox(height: RevericSpacing.sm),
          TwoColumnGrid(
            children: [
              for (final preset in ['overview', 'street_view'])
                PresetCard(
                  key: ValueKey('director-world-$preset'),
                  selected: false,
                  title: tr(context, 'world_$preset'),
                  tooltip: tr(context, 'world_$preset'),
                  onTap: () {
                    explore(aerial: preset == 'overview');
                    if (inSheet) {
                      Navigator.of(context).maybePop();
                    }
                  },
                ),
            ],
          ),
          const SizedBox(height: RevericSpacing.sm),
          RevericButton.secondary(
            key: const ValueKey('director-world-shuffle'),
            icon: RevericIcons.shuffle_outlined,
            label: tr(context, 'world_seed'),
            size: RevericButtonSize.compact,
            onPressed: enabled
                ? () => set('seed', ((world['seed'] as int) + 1) & worldSeedMax)
                : null,
          ),
          PanelTitle(tr(context, 'world_environment'), top: RevericSpacing.lg),
          MergeSemantics(
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    tr(context, 'world_crowd'),
                    style: RevericTheme.typographyOf(context).uiSmall,
                  ),
                ),
                RevericCheckbox(
                  key: const ValueKey('director-world-crowd'),
                  value: world['crowd'],
                  onChanged: enabled ? (v) => set('crowd', v) : null,
                ),
              ],
            ),
          ),
          _TimeSlider(
            hour: (world['hour'] as num).toDouble(),
            onCommit: enabled ? (v) => set('hour', v) : null,
          ),
          RevericSelect<String>(
            key: const ValueKey('director-world-weather'),
            label: tr(context, 'world_weather'),
            value: world['weather'],
            enabled: enabled,
            items: [
              for (final weather in worldWeather)
                RevericSelectItem(
                  value: weather,
                  label: tr(context, 'world_$weather'),
                ),
            ],
            onChanged: (v) => set('weather', v),
          ),
          PanelTitle(tr(context, 'world_brush'), top: RevericSpacing.lg),
          TwoColumnGrid(
            children: [
              for (final kind in worldBrushKinds)
                PresetCard(
                  key: ValueKey('director-brush:$kind'),
                  title: tr(context, 'brush_$kind'),
                  selected: session.brush == kind,
                  onTap: enabled && !session.pathEditor.active
                      ? () => brush(kind)
                      : null,
                ),
            ],
          ),
          const SizedBox(height: RevericSpacing.sm),
          Text(tr(context, 'brush_hint'), style: help),
          const Divider(height: RevericSpacing.x2l),
          RevericButton.text(
            key: const ValueKey('director-world-clear'),
            label: tr(context, 'world_remove'),
            size: RevericButtonSize.compact,
            onPressed: enabled ? () => edit((j) => j.remove('world')) : null,
          ),
          Text(tr(context, 'world_remove_hint'), style: help),
        ],
      ],
    );
  }
}

// 拖动时只刷新读数，松手后提交一条可撤销的环境修改。
class _TimeSlider extends HookWidget {
  const _TimeSlider({required this.hour, required this.onCommit});
  final double hour;
  final ValueChanged<double>? onCommit;

  @override
  Widget build(BuildContext context) {
    final draft = useState<double?>(null);
    final value = draft.value ?? hour;
    final minutes = (value * 60).round();
    final clock =
        "${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}";
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                tr(context, 'world_hour'),
                style: RevericTheme.typographyOf(context).uiSmall,
              ),
            ),
            Text(
              clock,
              style: RevericTheme.typographyOf(context).uiSmallSemibold,
            ),
          ],
        ),
        Slider(
          key: const ValueKey('director-world-hour'),
          value: value,
          max: 24,
          divisions: 96,
          onChanged: onCommit == null ? null : (v) => draft.value = v,
          onChangeEnd: (v) {
            draft.value = null;
            onCommit?.call(v);
          },
        ),
      ],
    );
  }
}
