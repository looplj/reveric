// 职责: 按分组和类型浏览布景，以物体 ID 选择、显隐、移除或进入编辑和重绘。
// 关联文件:
//   lib/shared/widgets/director/panels/world.dart
//   lib/shared/widgets/director/panels/scenery_edit.dart
//   lib/shared/services/director/locations.dart
//   lib/shared/services/director/session.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules: .agents/rules/hooks.md
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_button.dart';
import '../../../components/reveric_checkbox.dart';
import '../../../components/reveric_select.dart';
import '../../../models/director/document.dart';
import '../../../services/director/locations.dart';
import '../../../services/director/session.dart';
import '../../../theme/theme.dart';
import '../../confirm_dialog.dart';
import '../strings.dart';
import 'common.dart';
import 'placement.dart';
import 'scenery_edit.dart';

class SceneryItemsPanel extends HookWidget {
  const SceneryItemsPanel({
    super.key,
    required this.session,
    required this.items,
    required this.start,
  });
  final DirectorSession session;
  final List<Json> items;
  final StartBrush start;

  @override
  Widget build(BuildContext context) {
    final group = useState<String?>(null);
    final kind = useState<String?>(null);
    final selected = useState(session.lastWorldItemId);
    final typo = RevericTheme.typographyOf(context);
    final muted = typo.uiTiny.copyWith(
      color: RevericTheme.colorsOf(context).textMuted,
    );
    if (items.isEmpty) {
      return Text(tr(context, 'world_none'), style: muted);
    }
    String zone(String id) => id.isEmpty
        ? tr(context, 'world_ungrouped')
        : locationGroups.contains(id)
        ? tr(context, 'zone_$id')
        : id;
    final groups = <String>{for (final item in items) item['group'] ?? ''};
    final activeGroup = groups.contains(group.value) ? group.value : null;
    final grouped = items.where(
      (item) => activeGroup == null || (item['group'] ?? '') == activeGroup,
    );
    final types = <String>{for (final item in grouped) item['kind']};
    final activeKind = types.contains(kind.value) ? kind.value : null;
    final filtered = grouped
        .where((item) => activeKind == null || item['kind'] == activeKind)
        .toList();
    final current =
        filtered.where((e) => e['id'] == selected.value).firstOrNull ??
        filtered.first;
    final id = current['id'] as String;
    final visible = current['visible'] != false;

    Future<void> remove() async {
      final original = session.history.document;
      final ok = await showConfirmDialog(
        context,
        title: tr(context, 'world_remove_item'),
        message: tr(context, "brush_${current['kind']}"),
        confirmLabel: tr(context, 'delete'),
      );
      if (ok && context.mounted && original == session.history.document) {
        session.attempt(
          () => session.history.execute(
            (j) =>
                (j['world']['items'] as List).removeWhere((e) => e['id'] == id),
          ),
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RevericSelect<String>(
          key: const ValueKey('director-scenery-group'),
          label: tr(context, 'world_group'),
          value: activeGroup == null ? '' : 'g:$activeGroup',
          searchable: groups.length > 8,
          items: [
            RevericSelectItem(value: '', label: tr(context, 'group_all')),
            for (final g in groups)
              RevericSelectItem(value: 'g:$g', label: zone(g)),
          ],
          onChanged: (v) {
            group.value = v.isEmpty ? null : v.substring(2);
            kind.value = null;
          },
        ),
        if (activeGroup != null && activeGroup.isNotEmpty)
          RevericButton.text(
            key: const ValueKey('director-group-move'),
            label: tr(context, 'world_group_move'),
            size: RevericButtonSize.compact,
            onPressed: () => moveScenery(context, session, activeGroup),
          ),
        const SizedBox(height: RevericSpacing.sm),
        RevericSelect<String>(
          key: const ValueKey('director-scenery-type'),
          label: tr(context, 'world_type'),
          value: activeKind ?? '',
          items: [
            RevericSelectItem(value: '', label: tr(context, 'group_all')),
            for (final type in types)
              RevericSelectItem(value: type, label: tr(context, 'brush_$type')),
          ],
          onChanged: (v) => kind.value = v.isEmpty ? null : v,
        ),
        PanelTitle(
          tr(context, 'world_items'),
          note: '${filtered.length}',
          top: RevericSpacing.lg,
        ),
        SizedBox(
          height: RevericSizes.touchTargetSize * filtered.length.clamp(1, 4),
          child: ListView.builder(
            key: ValueKey((activeGroup, activeKind)),
            primary: false,
            padding: EdgeInsets.zero,
            itemCount: filtered.length,
            itemBuilder: (context, i) {
              final item = filtered[i];
              final p = (item['points'] as List).first;
              return PanelRow(
                key: ValueKey("director-scenery-item:${item['id']}"),
                title: "${tr(context, 'brush_${item['kind']}')} · ${i + 1}",
                subtitle:
                    "${zone(item['group'] ?? '')} · ${p[0].toStringAsFixed(1)}, ${p[1].toStringAsFixed(1)}",
                selected: item['id'] == id,
                icon: item['visible'] == false
                    ? RevericIcons.visibility_off
                    : RevericIcons.cube,
                onTap: () {
                  session.lastWorldItemId = item['id'];
                  selected.value = item['id'];
                },
              );
            },
          ),
        ),
        const Divider(height: RevericSpacing.x2l),
        Text(
          tr(context, "brush_${current['kind']}"),
          style: typo.uiSmallSemibold,
        ),
        SelectableText("${tr(context, 'world_id')} · $id", style: muted),
        MergeSemantics(
          child: Row(
            children: [
              Expanded(
                child: Text(tr(context, 'visible'), style: typo.uiSmall),
              ),
              RevericCheckbox(
                key: const ValueKey('director-scenery-visible'),
                value: visible,
                onChanged: (v) => session.attempt(
                  () => session.history.execute((j) {
                    (j['world']['items'] as List).firstWhere(
                      (e) => e['id'] == id,
                    )['visible'] = v;
                  }),
                ),
              ),
            ],
          ),
        ),
        RevericButton.secondary(
          key: const ValueKey('director-scenery-edit'),
          label: tr(context, 'edit'),
          size: RevericButtonSize.compact,
          onPressed: () => editScenery(context, session, current),
        ),
        if (worldPathKinds.contains(current['kind']))
          RevericButton.text(
            key: const ValueKey('director-scenery-redraw'),
            label: tr(context, 'world_redraw'),
            size: RevericButtonSize.compact,
            onPressed: session.pathEditor.active
                ? null
                : () => start(current['kind'], redraw: id),
          ),
        RevericButton.text(
          key: const ValueKey('director-scenery-remove'),
          label: tr(context, 'delete'),
          size: RevericButtonSize.compact,
          onPressed: remove,
        ),
      ],
    );
  }
}
