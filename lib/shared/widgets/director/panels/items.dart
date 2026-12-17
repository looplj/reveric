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
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_button.dart';
import '../../../components/reveric_checkbox.dart';
import '../../../components/reveric_context_menu.dart';
import '../../../components/reveric_icon_button.dart';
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
    this.focusItem,
    this.inSheet = false,
  });
  final DirectorSession session;
  final List<Json> items;
  final StartBrush start;
  final ValueChanged<Json>? focusItem;
  final bool inSheet;

  @override
  Widget build(BuildContext context) {
    final group = useState<String?>(null);
    final kind = useState<String?>(null);
    final selected = useState(session.lastWorldItemId);
    final scroll = useScrollController();
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final muted = typo.uiTiny.copyWith(color: colors.textMuted);
    final enabled = !session.readOnly && !session.hasPendingInput;
    if (items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.lg),
        child: Align(
          alignment: Alignment.topLeft,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(RevericSpacing.sm),
            decoration: BoxDecoration(
              color: colors.surface,
              border: Border.all(color: colors.borderSubtle),
              borderRadius: BorderRadius.circular(RevericRadius.medium),
            ),
            child: Text(tr(context, 'world_none'), style: muted),
          ),
        ),
      );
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
    final currentIndex = filtered.indexWhere((e) => e['id'] == selected.value);
    final current = currentIndex >= 0 ? filtered[currentIndex] : filtered.first;
    final id = current['id'] as String;
    final visible = current['visible'] != false;
    final currentPoint = (current['points'] as List).first;

    useEffect(() {
      if (currentIndex <= 0) {
        return null;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted || !scroll.hasClients) {
          return;
        }
        final target = currentIndex * 48.0;
        final pos = scroll.position;
        if (target < pos.pixels || target > pos.pixels + pos.viewportDimension) {
          scroll.jumpTo(target.clamp(0.0, pos.maxScrollExtent));
        }
      });
      return null;
    }, [activeGroup, activeKind]);

    Future<void> removeItem(Json target) async {
      if (!enabled) {
        return;
      }
      final targetId = target['id'] as String;
      final original = session.history.document;
      final ok = await showConfirmDialog(
        context,
        title: tr(context, 'world_remove_item'),
        message: tr(context, "brush_${target['kind']}"),
        confirmLabel: tr(context, 'delete'),
      );
      if (ok && context.mounted && original == session.history.document) {
        session.attempt(
          () => session.history.execute(
            (j) => (j['world']['items'] as List).removeWhere(
              (e) => e['id'] == targetId,
            ),
          ),
        );
      }
    }

    void focusTarget(Json target) {
      focusItem?.call(target);
      if (inSheet) {
        Navigator.of(context).maybePop();
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: RevericSelect<String>(
                      key: const ValueKey('director-scenery-group'),
                      label: tr(context, 'world_group'),
                      value: activeGroup == null ? '' : 'g:$activeGroup',
                      searchable: groups.length > 8,
                      height: RevericSizes.fieldHeightSm,
                      items: [
                        RevericSelectItem(
                          value: '',
                          label: tr(context, 'group_all'),
                        ),
                        for (final g in groups)
                          RevericSelectItem(value: 'g:$g', label: zone(g)),
                      ],
                      onChanged: (v) {
                        group.value = v.isEmpty ? null : v.substring(2);
                        kind.value = null;
                      },
                    ),
                  ),
                  const SizedBox(width: RevericSpacing.xs),
                  Expanded(
                    child: RevericSelect<String>(
                      key: const ValueKey('director-scenery-type'),
                      label: tr(context, 'world_type'),
                      value: activeKind ?? '',
                      height: RevericSizes.fieldHeightSm,
                      items: [
                        RevericSelectItem(
                          value: '',
                          label: tr(context, 'group_all'),
                        ),
                        for (final type in types)
                          RevericSelectItem(
                            value: type,
                            label: tr(context, 'brush_$type'),
                          ),
                      ],
                      onChanged: (v) => kind.value = v.isEmpty ? null : v,
                    ),
                  ),
                ],
              ),
              if (activeGroup != null && activeGroup.isNotEmpty) ...[
                const SizedBox(height: RevericSpacing.xs),
                RevericButton.secondary(
                  key: const ValueKey('director-group-move'),
                  icon: RevericIcons.arrows_out,
                  label: tr(context, 'world_group_move'),
                  size: RevericButtonSize.compact,
                  onPressed: enabled
                      ? () => moveScenery(context, session, activeGroup)
                      : null,
                ),
              ],
              PanelTitle(
                tr(context, 'world_items'),
                note: '${filtered.length}',
                top: RevericSpacing.md,
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            key: ValueKey((activeGroup, activeKind)),
            controller: scroll,
            primary: false,
            padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.lg),
            itemCount: filtered.length,
            itemBuilder: (context, i) {
              final item = filtered[i];
              final itemId = item['id'] as String;
              final itemKind = item['kind'] as String;
              final p = (item['points'] as List).first;
              return PanelRow(
                key: ValueKey('director-scenery-item:$itemId'),
                title: "${tr(context, 'brush_$itemKind')} · ${i + 1}",
                subtitle:
                    "${zone(item['group'] ?? '')} · ${(p[0] as num).toStringAsFixed(1)}, ${(p[1] as num).toStringAsFixed(1)}",
                selected: itemId == id,
                icon: item['visible'] == false
                    ? RevericIcons.visibility_off
                    : worldKindIcon(itemKind),
                onTap: () {
                  session.lastWorldItemId = itemId;
                  selected.value = itemId;
                },
                menu: () => [
                  if (focusItem != null)
                    RevericMenuItem(
                      label: tr(context, 'world_focus'),
                      icon: RevericIcons.crosshair_simple,
                      onTap: () => focusTarget(item),
                    ),
                  RevericMenuItem(
                    label: tr(context, 'edit'),
                    icon: RevericIcons.edit_outlined,
                    enabled: enabled,
                    onTap: () => editScenery(context, session, item),
                  ),
                  if (worldPathKinds.contains(itemKind))
                    RevericMenuItem(
                      label: tr(context, 'world_redraw'),
                      icon: RevericIcons.create_outlined,
                      enabled: enabled && !session.pathEditor.active,
                      onTap: () => start(itemKind, redraw: itemId),
                    ),
                  RevericMenuItem(
                    label: tr(context, 'world_copy_id'),
                    icon: RevericIcons.copy_outlined,
                    onTap: () => Clipboard.setData(ClipboardData(text: itemId)),
                  ),
                  RevericMenuItem(
                    label: tr(context, 'delete'),
                    icon: RevericIcons.delete_outline,
                    labelColor: colors.error,
                    iconColor: colors.error,
                    enabled: enabled,
                    onTap: () => removeItem(item),
                  ),
                ],
              );
            },
          ),
        ),
        Container(
          margin: const EdgeInsets.fromLTRB(
            RevericSpacing.lg,
            RevericSpacing.sm,
            RevericSpacing.lg,
            RevericSpacing.lg,
          ),
          padding: const EdgeInsets.all(RevericSpacing.sm),
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border.all(color: colors.borderSubtle),
            borderRadius: BorderRadius.circular(RevericRadius.large),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  RevericIcon(
                    worldKindIcon(current['kind']),
                    size: RevericSizes.buttonIconSize,
                    color: colors.accentWarm,
                  ),
                  const SizedBox(width: RevericSpacing.xs),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr(context, "brush_${current['kind']}"),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: typo.uiSmallSemibold,
                        ),
                        Text(
                          "${zone(current['group'] ?? '')} · ${(currentPoint[0] as num).toStringAsFixed(1)}, ${(currentPoint[1] as num).toStringAsFixed(1)}",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: muted,
                        ),
                      ],
                    ),
                  ),
                  RevericIconButton(
                    key: const ValueKey('director-scenery-copy-id'),
                    icon: RevericIcons.copy_outlined,
                    tooltip: tr(context, 'world_copy_id'),
                    onPressed: () => Clipboard.setData(ClipboardData(text: id)),
                  ),
                  if (focusItem != null)
                    RevericIconButton(
                      key: const ValueKey('director-scenery-focus'),
                      icon: RevericIcons.crosshair_simple,
                      tooltip: tr(context, 'world_focus'),
                      onPressed: () => focusTarget(current),
                    ),
                  RevericCheckbox(
                    key: const ValueKey('director-scenery-visible'),
                    value: visible,
                    onChanged: enabled
                        ? (v) => session.attempt(
                            () => session.history.execute((j) {
                              (j['world']['items'] as List).firstWhere(
                                (e) => e['id'] == id,
                              )['visible'] = v;
                            }),
                          )
                        : null,
                  ),
                ],
              ),
              const SizedBox(height: RevericSpacing.sm),
              if (worldPathKinds.contains(current['kind'])) ...[
                RevericButton.secondary(
                  key: const ValueKey('director-scenery-redraw'),
                  icon: RevericIcons.create_outlined,
                  label: tr(context, 'world_redraw'),
                  size: RevericButtonSize.compact,
                  onPressed: enabled && !session.pathEditor.active
                      ? () => start(current['kind'], redraw: id)
                      : null,
                ),
                const SizedBox(height: RevericSpacing.xs),
              ],
              Row(
                children: [
                  Expanded(
                    child: RevericButton.secondary(
                      key: const ValueKey('director-scenery-edit'),
                      icon: RevericIcons.edit_outlined,
                      label: tr(context, 'edit'),
                      size: RevericButtonSize.compact,
                      onPressed: enabled
                          ? () => editScenery(context, session, current)
                          : null,
                    ),
                  ),
                  const SizedBox(width: RevericSpacing.xs),
                  RevericButton.danger(
                    key: const ValueKey('director-scenery-remove'),
                    icon: RevericIcons.delete_outline,
                    label: tr(context, 'delete'),
                    size: RevericButtonSize.compact,
                    onPressed: enabled ? () => removeItem(current) : null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
