// 职责: 按类别和关键词浏览内置道具、布景画笔和本机 GLB，在视口中放置素材。
// 关联文件:
//   lib/shared/models/director/prop_catalog.dart
//   lib/shared/services/director/session.dart
//   lib/shared/widgets/director/sidebar.dart
//   lib/shared/widgets/director/panels/local_props.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/search-debounce.md
//   .agents/rules/performance.md
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/horizontal_wheel_scroll.dart';
import '../../../components/reveric_filter_chip.dart';
import '../../../components/reveric_icon_button.dart';
import '../../../components/reveric_placeholder.dart';
import '../../../components/reveric_search_field.dart';
import '../../../components/reveric_select.dart';
import '../../../models/director/document.dart';
import '../../../models/director/presets.dart';
import '../../../services/director/session.dart';
import '../../../theme/theme.dart';
import '../strings.dart';
import 'common.dart';
import 'local_props.dart';

class DirectorPropsPanel extends HookWidget {
  const DirectorPropsPanel({
    super.key,
    required this.session,
    this.inSheet = false,
  });
  final DirectorSession session;
  final bool inSheet;

  @override
  Widget build(BuildContext context) {
    final search = useDebouncedSearch();
    final group = useState('builtin');
    final alternate = useState(false);
    final local = group.value == 'local';
    final scroll = useScrollController(keepScrollOffset: false);
    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted && scroll.hasClients) {
          scroll.jumpTo(0);
        }
      });
      return null;
    }, [group.value, search.query, scroll]);

    final labels = {
      'builtin': tr(context, 'props_builtin'),
      'local': tr(context, 'props_local'),
      'brush': tr(context, 'world_brush'),
      for (final id in _orderedGroups) id: tr(context, 'props_$id'),
    };
    final mobile = Theme.of(context).platform == TargetPlatform.android;
    void changeGroup(String next) {
      if (next == group.value) {
        return;
      }
      if (next == 'local' || local) {
        search.controller.clear();
      }
      group.value = next;
    }

    final filters = Column(
      children: [
        Row(
          children: [
            Expanded(
              child: RevericSearchField(
                key: const ValueKey('director-prop-search'),
                controller: search.controller,
                hint: tr(context, 'search_props'),
              ),
            ),
            if (!local)
              RevericIconButton(
                key: const ValueKey('director-prop-angle'),
                icon: alternate.value
                    ? RevericIcons.arrow_counter_clockwise
                    : RevericIcons.arrow_clockwise,
                tooltip: tr(context, 'props_angle'),
                onPressed: () => alternate.value = !alternate.value,
              ),
          ],
        ),
        if (mobile)
          HorizontalWheelScroll(
            builder: (context, controller) => SingleChildScrollView(
              controller: controller,
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: RevericSpacing.xs,
                children: [
                  for (final entry in labels.entries)
                    RevericFilterChip(
                      key: ValueKey('director-prop-group:${entry.key}'),
                      selected: group.value == entry.key,
                      label: entry.value,
                      onTap: () => changeGroup(entry.key),
                    ),
                ],
              ),
            ),
          )
        else ...[
          const SizedBox(height: RevericSpacing.xs),
          RevericSelect<String>(
            key: const ValueKey('director-prop-group'),
            value: group.value,
            items: [
              for (final entry in labels.entries)
                RevericSelectItem(value: entry.key, label: entry.value),
            ],
            onChanged: changeGroup,
          ),
          const SizedBox(height: RevericSpacing.sm),
        ],
      ],
    );

    return LayoutBuilder(
      builder: (context, bounds) {
        // 横屏软键盘压缩可用高度时，筛选区也要能滚出视口；水平留白放在滚动容器内，避免桌面滚动条压住卡片。
        return Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: bounds.maxHeight * .65),
              child: SingleChildScrollView(
                primary: false,
                padding: const EdgeInsets.fromLTRB(
                  RevericSpacing.lg,
                  RevericSpacing.sm,
                  RevericSpacing.lg,
                  0,
                ),
                child: filters,
              ),
            ),
            Expanded(
              child: CustomScrollView(
                controller: scroll,
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: RevericSpacing.lg,
                    ),
                    sliver: local
                        ? LocalPropsPanel(session: session, query: search.query)
                        : _BuiltInProps(
                            session: session,
                            inSheet: inSheet,
                            group: group.value,
                            query: search.query,
                            alternate: alternate.value,
                          ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

// 首屏保留基本体，并让带预览的分类紧随其后。
final _previewGroups = {
  for (final p in propPresets)
    if (p.thumbnail != null) p.group,
};
final _orderedGroups = {'basic', ..._previewGroups, ...propGroups};

// 索引仅由随包目录生成，语言切换时中英文都能命中。
final _searchTerms = {for (final p in propPresets) p: p.searchText};

class _BuiltInProps extends HookWidget {
  const _BuiltInProps({
    required this.session,
    required this.inSheet,
    required this.group,
    required this.query,
    required this.alternate,
  });

  final DirectorSession session;
  final bool inSheet, alternate;
  final String group, query;

  @override
  Widget build(BuildContext context) {
    useListenableSelector(session.pathEditor, () => session.pathEditor.active);
    final enabled = !session.readOnly && !session.hasPendingInput;
    final categoryNames = {
      for (final id in _orderedGroups)
        id: tr(context, 'props_$id').toLowerCase(),
    };
    final terms = useMemoized(() => query.split(RegExp(r'\s+')), [query]);
    final groups = useMemoized(() {
      final results = <String, List<PropPreset>>{};
      for (final prop in propPresets) {
        if (group != 'builtin' && prop.group != group) {
          continue;
        }
        if (query.isEmpty ||
            terms.every(
              (term) =>
                  categoryNames[prop.group]!.contains(term) ||
                  _searchTerms[prop]!.contains(term),
            )) {
          (results[prop.group] ??= []).add(prop);
        }
      }
      return results;
    }, [group, terms, ...categoryNames.values]);
    final brushLabel = tr(context, 'world_brush').toLowerCase();
    final brushes = [
      if (group == 'builtin' || group == 'brush')
        for (final kind in worldKinds)
          if (terms.every(
            'world $brushLabel $kind ${worldTitles[kind]!.$1} ${worldTitles[kind]!.$2}'
                .toLowerCase()
                .contains,
          ))
            kind,
    ];
    void paint(String kind) {
      if (session.brush == kind) {
        session.setTool('select');
        return;
      }
      session.startBrush(kind);
      if (session.brush != null && inSheet) {
        Navigator.of(context).maybePop();
      }
    }

    return SliverMainAxisGroup(
      slivers: [
        if (groups.isEmpty && brushes.isEmpty)
          SliverToBoxAdapter(
            child: RevericPlaceholder.empty(
              compact: true,
              icon: RevericIcons.cube,
              title: tr(context, 'no_match'),
            ),
          ),
        // 搜索时按预设顺序展示，先呈现基础道具，再展示相关衍生款式。
        for (final id in query.isEmpty ? _orderedGroups : groups.keys)
          if (groups[id] case final results?) ...[
            SliverToBoxAdapter(
              child: PanelTitle(
                tr(context, 'props_$id'),
                note: '${results.length}',
                top: RevericSpacing.sm,
              ),
            ),
            SliverGrid.builder(
              itemCount: results.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: RevericSpacing.xs,
                mainAxisSpacing: RevericSpacing.xs,
                mainAxisExtent: !_previewGroups.contains(id)
                    ? RevericSizes.touchTargetSize
                    : RevericSizes.directorAspectCard +
                          RevericSizes.touchTargetSize,
              ),
              itemBuilder: (context, i) {
                final prop = results[i];
                final title = tr(context, 'prop_${prop.name}');
                final thumbnail = alternate
                    ? prop.alternateThumbnail
                    : prop.thumbnail;
                return PresetCard(
                  key: ValueKey('director-prop:${prop.geometry}'),
                  title: title,
                  tooltip: title,
                  icon: thumbnail == null ? RevericIcons.cube : null,
                  preview: thumbnail == null
                      ? null
                      : Image.asset(
                          thumbnail,
                          fit: BoxFit.contain,
                          excludeFromSemantics: true,
                          gaplessPlayback: true,
                        ),
                  selected: false,
                  onTap: !enabled
                      ? null
                      : () => session.attempt(() {
                          if (session.brush != null) {
                            session.setTool('select');
                          }
                          session.history.addObject(
                            prop.geometry,
                            '$title ${session.history.document.objects.length + 1}',
                          );
                        }),
                );
              },
            ),
          ],
        if (brushes.isNotEmpty)
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PanelTitle(
                  tr(context, 'world_brush'),
                  note: '${brushes.length}',
                  top: RevericSpacing.sm,
                ),
                Text(
                  tr(context, 'brush_hint'),
                  style: RevericTheme.typographyOf(context).uiTiny.copyWith(
                    color: RevericTheme.colorsOf(context).textMuted,
                  ),
                ),
                const SizedBox(height: RevericSpacing.sm),
                TwoColumnGrid(
                  children: [
                    for (final kind in brushes)
                      ConstrainedBox(
                        constraints: const BoxConstraints(
                          minHeight: RevericSizes.touchTargetSize,
                        ),
                        child: PresetCard(
                          key: ValueKey('director-prop-brush:$kind'),
                          title: tr(context, 'brush_$kind'),
                          tooltip: tr(context, 'brush_$kind'),
                          selected: session.brush == kind,
                          icon: worldKindIcon(kind),
                          onTap: !enabled || session.pathEditor.active
                              ? null
                              : () => paint(kind),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: RevericSpacing.lg)),
      ],
    );
  }
}
