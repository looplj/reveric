// 职责: 移动端作品聚合页 — 在同一 Tab 内通过顶部子 Tab 切换小说、剧本与画布库并保留各自状态。
// 关联文件:
//   lib/mobile/app.dart
//   lib/mobile/pages/library_page.dart
//   lib/mobile/providers/tab_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/mobile.json
//   assets/translations/zh-CN/mobile.json
//   assets/translations/en/library.json
//   assets/translations/zh-CN/library.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/hooks.md
//   .agents/rules/state-management.md
//   .agents/rules/icons.md
//   .agents/rules/i18n.md

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/components/reveric_select.dart';
import '../../shared/models/work_ref.dart';
import '../../shared/localization/app_localization.dart';
import '../../shared/localization/locale_keys.dart';
import '../../shared/models/content_kind.dart';
import '../../shared/theme/theme.dart';
import '../providers/tab_providers.dart';
import 'library_page.dart';

const List<({String kind, String icon, String labelKey})> _worksSubTabs = [
  (
    kind: contentKindNovel,
    icon: RevericIcons.menu_book_rounded,
    labelKey: LocaleKeys.mobileTabNovels,
  ),
  (
    kind: contentKindScreenplay,
    icon: RevericIcons.movie_outlined,
    labelKey: LocaleKeys.mobileTabScreenplays,
  ),
  (
    kind: contentKindCanvas,
    icon: RevericIcons.flow_arrow,
    labelKey: LocaleKeys.libraryContentKindCanvas,
  ),
];

class MobileWorksPage extends HookConsumerWidget {
  const MobileWorksPage({super.key, this.subTabKeys});

  /// 供新手引导按 contentKind 高亮对应子 Tab。
  final Map<String, GlobalKey>? subTabKeys;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final selectedKind = ref.watch(mobileWorksKindProvider);
    final devices = ref.watch(mobileWorkSourcesProvider);
    final selected = useState(localSource);
    final source = devices.containsKey(selected.value)
        ? selected.value
        : localSource;
    ref.listen(mobileWorkSourcesProvider, (_, next) {
      if (selected.value != localSource && !next.containsKey(selected.value)) {
        selected.value = localSource;
      }
    });
    final selectedIndex = switch (selectedKind) {
      contentKindScreenplay => 1,
      contentKindCanvas => 2,
      _ => 0,
    };
    // 仅保留当前设备访问过的书架，切换分类时沿用各自的搜索和滚动状态。
    final visited = useMemoized(() => <int>{}, [source])..add(selectedIndex);

    return Scaffold(
      backgroundColor: colors.canvas,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (devices.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: RevericSpacing.x3l,
                  vertical: RevericSpacing.sm,
                ),
                child: RevericSelect<SourceRef>(
                  key: const ValueKey('mobile_works_source'),
                  value: source,
                  items: [
                    RevericSelectItem(
                      value: localSource,
                      label: context.t(LocaleKeys.mobileThisDevice),
                    ),
                    for (final entry in devices.entries)
                      RevericSelectItem(value: entry.key, label: entry.value),
                  ],
                  onChanged: (value) => selected.value = value,
                ),
              ),
            _WorksSubTabBar(
              selectedKind: selectedKind,
              subTabKeys: subTabKeys,
              onSelect: (kind) =>
                  ref.read(mobileWorksKindProvider.notifier).set(kind),
            ),
            Expanded(
              child: IndexedStack(
                index: selectedIndex,
                children: [
                  for (final (index, tab) in _worksSubTabs.indexed)
                    if (visited.contains(index))
                      MobileLibraryPage(
                        key: ValueKey((source, tab.kind)),
                        source: source,
                        contentKind: tab.kind,
                        embedded: true,
                      )
                    else
                      const SizedBox.shrink(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WorksSubTabBar extends StatelessWidget {
  const _WorksSubTabBar({
    required this.selectedKind,
    required this.onSelect,
    this.subTabKeys,
  });

  final String selectedKind;
  final ValueChanged<String> onSelect;
  final Map<String, GlobalKey>? subTabKeys;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    return Container(
      decoration: BoxDecoration(
        color: colors.canvas,
        border: Border(bottom: BorderSide(color: colors.borderSubtle)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.x2l),
      child: Row(
        children: [
          for (final tab in _worksSubTabs)
            Expanded(
              child: KeyedSubtree(
                key: subTabKeys?[tab.kind],
                child: _WorksSubTabItem(
                  kind: tab.kind,
                  icon: tab.icon,
                  label: context.t(tab.labelKey),
                  selected: tab.kind == selectedKind,
                  colors: colors,
                  typo: typo,
                  onTap: () => onSelect(tab.kind),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _WorksSubTabItem extends StatelessWidget {
  const _WorksSubTabItem({
    required this.kind,
    required this.icon,
    required this.label,
    required this.selected,
    required this.colors,
    required this.typo,
    required this.onTap,
  });

  final String kind;
  final String icon;
  final String label;
  final bool selected;
  final RevericColors colors;
  final RevericTypography typo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? colors.textPrimary : colors.textMuted;
    return Semantics(
      selected: selected,
      button: true,
      label: label,
      child: InkWell(
        key: ValueKey('mobile_works_tab_$kind'),
        onTap: onTap,
        child: Container(
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? colors.accent : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              RevericIcon(
                icon,
                size: 16,
                color: selected ? colors.accent : colors.textSubtle,
              ),
              const SizedBox(width: RevericSpacing.xs),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: (selected ? typo.uiSemibold : typo.ui).copyWith(
                    color: color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
