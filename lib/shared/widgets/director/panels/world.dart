// 职责: 在侧栏组合环境设置、空白场地与可编辑预设、物体放置和管理。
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
import '../../../components/reveric_segmented_control.dart';
import '../../../services/director/locations.dart';
import '../../confirm_dialog.dart';
import 'scenery_edit.dart';
import 'placement.dart';
import 'items.dart';
import '../../../models/director/document.dart';
import '../../../services/director/session.dart';
import '../../../theme/theme.dart';
import '../strings.dart';
import 'common.dart';

class DirectorWorldPanel extends HookWidget {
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
    final document = session.history.document;
    final world = useMemoized(() => document.world, [document]);
    final section = useState('world_setup');
    final tab = world == null ? 'world_setup' : section.value;
    useListenableSelector(session.pathEditor, () => session.pathEditor.active);
    final colors = RevericTheme.colorsOf(context);
    final help = RevericTheme.typographyOf(
      context,
    ).uiTiny.copyWith(color: colors.textMuted);
    final enabled = !session.readOnly && !session.hasPendingInput;

    void edit(void Function(Json) change) {
      session.attempt(() => session.history.execute(change));
    }

    void set(String key, Object value) => edit((j) => j['world'][key] = value);
    void start(String kind, {double? spacing, String? redraw}) {
      session.startBrush(kind, spacing: spacing, redraw: redraw);
      if (session.brush != null && inSheet) {
        Navigator.of(context).maybePop();
      }
    }

    Future<void> replace(String? preset) async {
      if (!enabled) {
        return;
      }
      if (world != null &&
          (preset == null || (world['items'] as List).isNotEmpty)) {
        final confirmed = await showConfirmDialog(
          context,
          title: tr(context, preset == null ? 'world_remove' : 'world_replace'),
          message: tr(
            context,
            preset == null ? 'world_remove_hint' : 'world_replace_hint',
          ),
          confirmLabel: tr(context, 'apply'),
        );
        if (!confirmed ||
            !context.mounted ||
            session.history.document != document) {
          return;
        }
      }
      session.setTool('select');
      edit((j) {
        if (preset == null) {
          j.remove('world');
        } else {
          final current = j['world'] ??= newWorld();
          current['items'] = preset == 'blank'
              ? <Json>[]
              : buildLocation(preset, seed: current['seed'])['items'];
        }
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (world != null) ...[
          RevericSegmentedControl<String>(
            segments: [
              for (final key in ['world_setup', 'world_paint', 'world_manage'])
                RevericSegment(value: key, label: tr(context, key)),
            ],
            selected: tab,
            onChanged: (value) {
              session.setTool('select');
              section.value = value;
            },
          ),
          const SizedBox(height: RevericSpacing.sm),
        ],
        if (tab == 'world_paint')
          PlacementPanel(session: session, start: start)
        else if (tab == 'world_manage')
          SceneryItemsPanel(
            session: session,
            items: (world!['items'] as List).cast<Json>(),
            start: start,
          )
        else ...[
          PanelTitle(tr(context, 'world_templates')),
          for (final template in ['blank', ...locationPresets])
            PanelRow(
              key: ValueKey('director-world:$template'),
              title: tr(context, 'world_$template'),
              subtitle: tr(context, 'world_${template}_hint'),
              icon: switch (template) {
                'blank' => RevericIcons.terrain,
                'ancient_street' => RevericIcons.home,
                'canal_town' => RevericIcons.landscape,
                _ => RevericIcons.temple_buddhist_outlined,
              },
              selected: false,
              onTap: () => replace(template),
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
                  ? () =>
                        set('seed', ((world['seed'] as int) + 1) & worldSeedMax)
                  : null,
            ),
            PanelTitle(
              tr(context, 'world_environment'),
              top: RevericSpacing.lg,
            ),
            PanelRow(
              key: const ValueKey('director-terrain'),
              title: tr(context, 'world_terrain'),
              icon: RevericIcons.terrain,
              subtitle:
                  "${world['terrain']['size']} m · ${tr(context, 'world_relief')} ${world['terrain']['relief']}",
              selected: false,
              onTap: () => editTerrain(context, session, world['terrain']),
            ),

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
            const Divider(height: RevericSpacing.x2l),
            RevericButton.text(
              key: const ValueKey('director-world-clear'),
              label: tr(context, 'world_remove'),
              size: RevericButtonSize.compact,
              onPressed: enabled ? () => replace(null) : null,
            ),
            Text(tr(context, 'world_remove_hint'), style: help),
          ],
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
