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
import 'locations.dart';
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
    this.focusItem,
  });
  final DirectorSession session;
  final bool inSheet;
  final void Function({required bool aerial}) explore;
  final ValueChanged<Json>? focusItem;

  @override
  Widget build(BuildContext context) {
    final document = session.history.document;
    final world = useMemoized(() => document.world, [document]);
    final section = useState(
      session.brush != null && session.redrawId == null
          ? 'world_paint'
          : 'world_setup',
    );
    useOnListenableChange(session, () {
      if (session.brush != null &&
          session.redrawId == null &&
          section.value != 'world_paint') {
        section.value = 'world_paint';
      }
    });
    final tab = section.value;
    useListenableSelector(session.pathEditor, () => session.pathEditor.active);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final help = typo.uiTiny.copyWith(color: colors.textMuted);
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
      final changesEnvironment =
          preset != null &&
          preset != 'blank' &&
          !landscapePresets.contains(preset);
      if (document.objects.any((o) => o['set_dressing'] == true) ||
          world != null &&
              (preset == null ||
                  changesEnvironment ||
                  (world['items'] as List).isNotEmpty)) {
        final confirmed = await showConfirmDialog(
          context,
          title: tr(context, preset == null ? 'world_remove' : 'world_replace'),
          message: tr(
            context,
            preset == null
                ? 'world_remove_hint'
                : changesEnvironment
                ? 'world_replace_scene_hint'
                : 'world_replace_hint',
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
      final chinese = Localizations.localeOf(context).languageCode == 'zh';
      edit((j) {
        clearLocation(j);
        if (preset == null) {
          j.remove('world');
        } else if (preset == 'blank') {
          j['world'] ??= newWorld();
        } else {
          loadLocation(j, preset, chinese: chinese);
        }
      });
      if (document.objects.any((o) => o['id'] == session.selected) &&
          !session.history.document.objects.any(
            (o) => o['id'] == session.selected,
          )) {
        session.select(null);
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            RevericSpacing.lg,
            RevericSpacing.md,
            RevericSpacing.lg,
            RevericSpacing.sm,
          ),
          child: RevericSegmentedControl<String>(
            segments: [
              for (final key in ['world_setup', 'world_paint', 'world_manage'])
                RevericSegment(value: key, label: tr(context, key)),
            ],
            selected: tab,
            onChanged: (value) {
              if (session.brush != null) {
                session.setTool('select');
              }
              section.value = value;
            },
          ),
        ),
        Expanded(
          child: switch (tab) {
            'world_paint' => SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                RevericSpacing.lg,
                0,
                RevericSpacing.lg,
                RevericSpacing.lg,
              ),
              child: PlacementPanel(session: session, start: start),
            ),
            'world_manage' => SceneryItemsPanel(
              session: session,
              items: ((world?['items'] as List?) ?? const []).cast<Json>(),
              start: start,
              focusItem: focusItem,
              inSheet: inSheet,
            ),
            _ => SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                RevericSpacing.lg,
                0,
                RevericSpacing.lg,
                RevericSpacing.lg,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PanelTitle(tr(context, 'world_templates')),
                  LocationPicker(onPick: replace),
                  if (world == null) ...[
                    const SizedBox(height: RevericSpacing.sm),
                    Container(
                      padding: const EdgeInsets.all(RevericSpacing.sm),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        border: Border.all(color: colors.borderSubtle),
                        borderRadius: BorderRadius.circular(
                          RevericRadius.medium,
                        ),
                      ),
                      child: Text(tr(context, 'world_empty'), style: help),
                    ),
                  ] else ...[
                    const SizedBox(height: RevericSpacing.sm),
                    TwoColumnGrid(
                      children: [
                        for (final preset in ['overview', 'street_view'])
                          PresetCard(
                            key: ValueKey('director-world-$preset'),
                            selected: false,
                            icon: preset == 'overview'
                                ? RevericIcons.explore
                                : RevericIcons.person_simple_walk,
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
                          ? () => set(
                              'seed',
                              ((world['seed'] as int) + 1) & worldSeedMax,
                            )
                          : null,
                    ),
                    PanelTitle(
                      tr(context, 'world_environment'),
                      top: RevericSpacing.lg,
                    ),
                    Container(
                      padding: const EdgeInsets.all(RevericSpacing.sm),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        border: Border.all(color: colors.borderSubtle),
                        borderRadius: BorderRadius.circular(
                          RevericRadius.large,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          PanelRow(
                            key: const ValueKey('director-terrain'),
                            title: tr(context, 'world_terrain'),
                            icon: RevericIcons.terrain,
                            subtitle:
                                "${world['terrain']['size']} m · ${tr(context, 'world_relief')} ${world['terrain']['relief']}",
                            selected: false,
                            onTap: enabled
                                ? () => editTerrain(
                                    context,
                                    session,
                                    world['terrain'],
                                  )
                                : null,
                          ),
                          Divider(
                            height: RevericSpacing.md,
                            color: colors.borderSubtle,
                          ),
                          MergeSemantics(
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    tr(context, 'world_crowd'),
                                    style: typo.uiSmall,
                                  ),
                                ),
                                RevericCheckbox(
                                  key: const ValueKey('director-world-crowd'),
                                  value: world['crowd'],
                                  onChanged: enabled
                                      ? (v) => set('crowd', v)
                                      : null,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: RevericSpacing.sm),
                          _TimeSlider(
                            hour: (world['hour'] as num).toDouble(),
                            onCommit: enabled ? (v) => set('hour', v) : null,
                          ),
                          const SizedBox(height: RevericSpacing.sm),
                          RevericSelect<String>(
                            key: const ValueKey('director-world-weather'),
                            label: tr(context, 'world_weather'),
                            value: world['weather'],
                            enabled: enabled,
                            height: RevericSizes.fieldHeightSm,
                            items: [
                              for (final weather in worldWeather)
                                RevericSelectItem(
                                  value: weather,
                                  label: tr(context, 'world_$weather'),
                                  icon: switch (weather) {
                                    'overcast' => RevericIcons.cloud,
                                    'rain' => RevericIcons.water_drop_outlined,
                                    _ => RevericIcons.light_mode_outlined,
                                  },
                                ),
                            ],
                            onChanged: (v) => set('weather', v),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: RevericSpacing.lg),
                    RevericButton.danger(
                      key: const ValueKey('director-world-clear'),
                      icon: RevericIcons.delete_outline,
                      label: tr(context, 'world_remove'),
                      size: RevericButtonSize.compact,
                      onPressed: enabled ? () => replace(null) : null,
                    ),
                    const SizedBox(height: RevericSpacing.xs),
                    Text(tr(context, 'world_remove_hint'), style: help),
                  ],
                ],
              ),
            ),
          },
        ),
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
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Column(
      children: [
        Row(
          children: [
            Expanded(child: Text(tr(context, 'world_hour'), style: typo.uiSmall)),
            Text(
              clock,
              style: typo.uiSmallSemibold.copyWith(color: colors.accentWarm),
            ),
          ],
        ),
        const SizedBox(height: RevericSpacing.xs),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            activeTrackColor: colors.accentWarm,
            inactiveTrackColor: colors.border,
            thumbColor: colors.accentWarm,
            overlayShape: SliderComponentShape.noOverlay,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
          ),
          child: Slider(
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
        ),
      ],
    );
  }
}
