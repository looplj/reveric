// 职责: 按场景和戏份筛选模板，支持检索调度提示和分页查看实际取景。
// 关联文件:
//   lib/shared/widgets/director/panels/world.dart
//   lib/shared/models/director/locations.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/search-debounce.md
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_filter_chip.dart';
import '../../../components/reveric_icon_button.dart';
import '../../../components/reveric_search_field.dart';
import '../../../components/reveric_select.dart';
import '../../../models/director/catalog_search.dart';
import '../../../models/director/locations.dart';
import '../../../theme/theme.dart';
import '../strings.dart';
import 'common.dart';

class LocationPicker extends HookWidget {
  const LocationPicker({super.key, required this.onPick});
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final search = useDebouncedSearch();
    final setting = useState('all');
    final type = useState('all');
    final page = useState(0);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final labels = {
      for (final group in ['all', ...locationSettings.keys])
        group: tr(context, 'world_setting_$group'),
    };
    final pool = locationSettings[setting.value] ?? locationPresets;
    final allowed = locationTypes[type.value];
    final groups = <String, String>{};
    final entries = <CatalogEntry>[];
    for (final group in locationSettings.entries) {
      if (setting.value != 'all' && setting.value != group.key) {
        continue;
      }
      for (final id in group.value) {
        if (allowed != null && !allowed.contains(id)) {
          continue;
        }
        groups[id] = group.key;
        if (search.active) {
          entries.add(
            CatalogEntry(
              id,
              [tr(context, 'world_$id')],
              [
                group.key,
                labels[group.key]!,
                locationSearchTerms[id]!,
                tr(context, 'world_${id}_hint'),
                for (final tag in locationTypes.entries)
                  if (tag.value.contains(id)) ...[
                    tag.key,
                    tr(context, 'world_${tag.key}'),
                  ],
              ].join(' '),
            ),
          );
        }
      }
    }
    final ids = search.active
        ? searchCatalog(search.query, entries)
        : groups.keys;
    final matches = [for (final id in ids) (groups[id]!, id)];
    const size = 6;
    final pages = (matches.length / size).ceil();
    final current = pages == 0 ? 0 : page.value.clamp(0, pages - 1);
    final visible = matches.skip(current * size).take(size).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PanelRow(
          key: const ValueKey('director-world:blank'),
          title: tr(context, 'world_blank'),
          subtitle: tr(context, 'world_blank_hint'),
          icon: RevericIcons.terrain,
          selected: false,
          onTap: () => onPick('blank'),
        ),
        const SizedBox(height: RevericSpacing.xs),
        RevericSearchField(
          key: const ValueKey('director-location-search'),
          controller: search.controller,
          hint: tr(context, 'world_search'),
          onChanged: (_) => page.value = 0,
        ),
        const SizedBox(height: RevericSpacing.xs),
        RevericSelect<String>(
          key: const ValueKey('director-location-setting'),
          value: setting.value,
          items: [
            for (final entry in labels.entries)
              RevericSelectItem(value: entry.key, label: entry.value),
          ],
          onChanged: (value) {
            setting.value = value;
            page.value = 0;
          },
        ),
        const SizedBox(height: RevericSpacing.xs),
        Wrap(
          spacing: RevericSpacing.xxs,
          runSpacing: RevericSpacing.xxs,
          children: [
            for (final group in ['all', ...locationTypes.keys])
              RevericFilterChip(
                key: ValueKey('director-locations:$group'),
                selected: type.value == group,
                label: tr(
                  context,
                  group == 'all' ? 'group_all' : 'world_$group',
                ),
                count: group == 'all' ? pool.length : null,
                onTap: () {
                  type.value = group;
                  page.value = 0;
                },
              ),
          ],
        ),
        if (pages > 1)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              RevericIconButton(
                key: const ValueKey('director-locations-prev'),
                icon: RevericIcons.chevron_left,
                tooltip: tr(context, 'world_previous'),
                onPressed: current == 0 ? null : () => page.value = current - 1,
              ),
              Text(
                '${current + 1} / $pages',
                style: typo.uiTiny.copyWith(color: colors.textMuted),
              ),
              RevericIconButton(
                key: const ValueKey('director-locations-next'),
                icon: RevericIcons.chevron_right,
                tooltip: tr(context, 'world_next'),
                onPressed: current + 1 >= pages
                    ? null
                    : () => page.value = current + 1,
              ),
            ],
          )
        else
          const SizedBox(height: RevericSpacing.sm),
        if (matches.isEmpty)
          Text(
            tr(context, 'world_no_matches'),
            style: typo.uiSmall.copyWith(color: colors.textMuted),
          ),
        for (final (index, (group, id)) in visible.indexed) ...[
          if (setting.value == 'all' &&
              (index == 0 || visible[index - 1].$1 != group))
            PanelTitle(labels[group]!, top: RevericSpacing.xs),
          Material(
            color: Colors.transparent,
            child: InkWell(
              key: ValueKey('director-world:$id'),
              borderRadius: BorderRadius.circular(RevericRadius.medium),
              onTap: () => onPick(id),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: RevericSpacing.xs,
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(RevericRadius.medium),
                      child: SizedBox(
                        width: RevericSizes.directorAspectCard,
                        child: AspectRatio(
                          aspectRatio: 16 / 9,
                          child: Image.asset(
                            'assets/director/locations/$id.webp',
                            excludeFromSemantics: true,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: RevericSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tr(context, 'world_$id'),
                            style: typo.uiSmallSemibold.copyWith(
                              color: colors.textPrimary,
                            ),
                          ),
                          Text(
                            tr(context, 'world_${id}_hint'),
                            style: typo.uiTiny.copyWith(
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
