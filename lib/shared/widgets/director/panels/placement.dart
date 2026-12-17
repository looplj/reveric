// 职责: 选择场景笔刷、按点放置或沿线排布。
// 关联文件:
//   lib/shared/widgets/director/panels/world.dart
//   lib/shared/widgets/director/brush.dart
//   lib/shared/services/director/session.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
// 遵循的 Rules: .agents/rules/hooks.md
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_checkbox.dart';
import '../../../components/reveric_select.dart';
import '../../../models/director/document.dart';
import '../../../services/director/session.dart';
import '../../../theme/theme.dart';
import '../strings.dart';
import 'common.dart';

typedef StartBrush =
    void Function(String kind, {double? spacing, String? redraw});

class PlacementPanel extends HookWidget {
  const PlacementPanel({super.key, required this.session, required this.start});
  final DirectorSession session;
  final StartBrush start;

  @override
  Widget build(BuildContext context) {
    final row = useState(session.brushSpacing != null);
    final spacing = useState(session.brushSpacing ?? 5.0);
    final enabled =
        !session.readOnly &&
        !session.hasPendingInput &&
        !session.pathEditor.active;
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final help = typo.uiTiny.copyWith(color: colors.textMuted);

    void syncActivePointBrush(bool nextRow, double nextSpacing) {
      final current = session.brush;
      if (current != null &&
          session.redrawId == null &&
          worldPointKinds.contains(current)) {
        session.startBrush(current, spacing: nextRow ? nextSpacing : null);
      }
    }

    Widget grid(List<String> kinds) => TwoColumnGrid(
      children: [
        for (final kind in kinds)
          PresetCard(
            key: ValueKey('director-brush:$kind'),
            icon: worldKindIcon(kind),
            title: tr(context, 'brush_$kind'),
            tooltip: tr(context, 'brush_$kind'),
            selected: session.brush == kind && session.redrawId == null,
            onTap: !enabled
                ? null
                : () {
                    if (session.brush == kind && session.redrawId == null) {
                      session.setTool('select');
                    } else {
                      start(
                        kind,
                        spacing: row.value && worldPointKinds.contains(kind)
                            ? spacing.value
                            : null,
                      );
                    }
                  },
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PanelTitle(tr(context, 'world_brush')),
        Container(
          padding: const EdgeInsets.all(RevericSpacing.sm),
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border.all(color: colors.borderSubtle),
            borderRadius: BorderRadius.circular(RevericRadius.large),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MergeSemantics(
                child: Row(
                  children: [
                    Expanded(
                      child: Text(tr(context, 'world_rows'), style: typo.uiSmall),
                    ),
                    RevericCheckbox(
                      key: const ValueKey('director-row-mode'),
                      value: row.value,
                      onChanged: enabled
                          ? (next) {
                              row.value = next;
                              syncActivePointBrush(next, spacing.value);
                            }
                          : null,
                    ),
                  ],
                ),
              ),
              if (row.value) ...[
                const SizedBox(height: RevericSpacing.xs),
                RevericSelect<double>(
                  value: spacing.value,
                  label: tr(context, 'world_spacing'),
                  enabled: enabled,
                  height: RevericSizes.fieldHeightSm,
                  items: [
                    for (final step in const <double>[
                      .5,
                      1,
                      2,
                      3,
                      5,
                      8,
                      10,
                      12,
                      15,
                      20,
                      30,
                      50,
                    ])
                      RevericSelectItem(value: step, label: '$step'),
                  ],
                  onChanged: (v) {
                    spacing.value = v;
                    syncActivePointBrush(row.value, v);
                  },
                ),
              ],
              const SizedBox(height: RevericSpacing.xs),
              Text(
                tr(context, row.value ? 'world_row_hint' : 'brush_hint'),
                style: help,
              ),
            ],
          ),
        ),
        PanelTitle(tr(context, 'world_points'), top: RevericSpacing.lg),
        grid(worldPointKinds),
        PanelTitle(tr(context, 'world_paths'), top: RevericSpacing.lg),
        Text(tr(context, 'world_line_hint'), style: help),
        const SizedBox(height: RevericSpacing.sm),
        grid(worldPathKinds),
      ],
    );
  }
}
