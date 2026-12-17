// 职责: 道具面板 — 按名称与分组搜索并列出道具模板，点击即添加到场景。
// 关联文件:
//   lib/shared/services/director/session.dart
//   lib/shared/widgets/director/panels/common.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/search-debounce.md
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import '../../../components/reveric_search_field.dart';

import '../../../services/director/session.dart';
import '../../../models/director/presets.dart';
import '../../../theme/theme.dart';
import '../strings.dart';
import 'common.dart';

class DirectorPropsPanel extends HookWidget {
  const DirectorPropsPanel({super.key, required this.session});
  final DirectorSession session;

  @override
  Widget build(BuildContext context) {
    final document = session.history.document;
    final search = useDebouncedSearch();
    final props = propPresets
        .where(
          (p) =>
              search.query.isEmpty ||
              tr(
                context,
                'prop_${p.name}',
              ).toLowerCase().contains(search.query) ||
              tr(
                context,
                'props_${p.group}',
              ).toLowerCase().contains(search.query),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RevericSearchField(
          key: const ValueKey('director-prop-search'),
          controller: search.controller,
          hint: tr(context, 'search_props'),
        ),
        if (props.isEmpty)
          PanelTitle(tr(context, 'no_match'), top: RevericSpacing.sm),
        for (final group in propGroups)
          if (props.any((p) => p.group == group)) ...[
            PanelTitle(tr(context, 'props_$group'), top: RevericSpacing.sm),
            TwoColumnGrid(
              children: [
                for (final prop in props.where((p) => p.group == group))
                  PresetCard(
                    key: ValueKey('director-prop:${prop.geometry}'),
                    title: tr(context, 'prop_${prop.name}'),
                    icon: RevericIcons.cube,
                    selected: false,
                    onTap: () => session.attempt(
                      () => session.history.addObject(
                        prop.geometry,
                        '${tr(context, 'prop_${prop.name}')} ${document.objects.length + 1}',
                      ),
                    ),
                  ),
              ],
            ),
          ],
      ],
    );
  }
}
