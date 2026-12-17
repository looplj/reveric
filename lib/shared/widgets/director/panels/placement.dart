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
    final enabled = !session.hasPendingInput && !session.pathEditor.active;
    final help = RevericTheme.typographyOf(
      context,
    ).uiTiny.copyWith(color: RevericTheme.colorsOf(context).textMuted);
    Widget grid(List<String> kinds) => TwoColumnGrid(
      children: [
        for (final kind in kinds)
          PresetCard(
            key: ValueKey('director-brush:$kind'),
            title: tr(context, 'brush_$kind'),
            tooltip: tr(context, 'brush_$kind'),
            selected: session.brush == kind,
            onTap: !enabled
                ? null
                : () {
                    if (session.brush == kind) {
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
        MergeSemantics(
          child: Row(
            children: [
              Expanded(
                child: Text(
                  tr(context, 'world_rows'),
                  style: RevericTheme.typographyOf(context).uiSmall,
                ),
              ),
              RevericCheckbox(
                key: const ValueKey('director-row-mode'),
                value: row.value,
                onChanged: (next) {
                  row.value = next;
                  session.setTool('select');
                },
              ),
            ],
          ),
        ),
        if (row.value)
          RevericSelect<double>(
            value: spacing.value,
            label: tr(context, 'world_spacing'),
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
              session.setTool('select');
            },
          ),
        Text(
          tr(context, row.value ? 'world_row_hint' : 'brush_hint'),
          style: help,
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
