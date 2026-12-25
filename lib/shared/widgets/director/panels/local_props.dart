// 职责: 浏览本机已保存的 GLB，选择导入或将已有模型添加到当前场景。
// 关联文件:
//   lib/shared/services/director/prop_library.dart
//   lib/shared/services/director/session.dart
//   lib/shared/widgets/director/panels/props.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/file-access.md
//   .agents/rules/error-handling.md
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_button.dart';
import '../../../components/reveric_placeholder.dart';
import '../../../models/director/catalog_search.dart';
import '../../../services/director/prop_library.dart';
import '../../../services/director/session.dart';
import '../../../theme/theme.dart';
import '../strings.dart';
import 'common.dart';

String _formatDim(num value) {
  final fixed = value.toStringAsFixed(2);
  return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
}

class LocalPropsPanel extends HookWidget {
  const LocalPropsPanel({
    super.key,
    required this.session,
    required this.query,
    this.load = DirectorPropLibrary.list,
    this.pick = DirectorPropLibrary.pickAndImport,
    this.verify = DirectorPropLibrary.verify,
  });
  final DirectorSession session;
  final String query;
  final Future<List<LocalProp>> Function() load;
  final Future<LocalProp?> Function() pick;
  final Future<void> Function(String, List<num>) verify;

  @override
  Widget build(BuildContext context) {
    final revision = useState(0);
    final busy = useState(false);
    final failure = useState<String?>(null);
    final checking = useState<LocalProp?>(null);
    final rejected = useState<LocalProp?>(null);
    final recovery = useValueListenable(session.localPropsRevision);
    final generated = useValueListenable(DirectorPropLibrary.generatedRevision);
    final library = useMemoized(load, [
      load,
      revision.value,
      recovery,
      generated,
    ]);
    final snapshot = useFuture(library);
    final previous = useRef<List<LocalProp>?>(null);
    if (snapshot.hasData) {
      previous.value = snapshot.data;
    }
    final items = previous.value;
    final matches = useMemoized(() {
      if (items == null || query.isEmpty) {
        return items;
      }
      final byId = {for (final prop in items) prop.geometry: prop};
      return [
        for (final id in searchCatalog(query, items.map(CatalogEntry.local)))
          byId[id]!,
      ];
    }, [items, query]);
    final enabled =
        !session.readOnly &&
        !session.hasPendingInput &&
        !busy.value &&
        checking.value == null;

    void add(LocalProp prop) {
      session.attempt(() {
        if (session.brush != null) {
          session.setTool('select');
        }
        session.history.addLocalProp(prop);
      });
    }

    Future<void> reuse(LocalProp prop) async {
      if (busy.value || checking.value != null) {
        return;
      }
      checking.value = prop;
      rejected.value = null;
      try {
        // 列表只读取清单。真正添加实例前重新核对文件、摘要和清单尺寸。
        await verify(prop.geometry, prop.size);
        if (context.mounted) {
          add(prop);
        }
      } on LocalPropUnavailable {
        if (context.mounted) {
          rejected.value = prop;
        }
      } finally {
        if (context.mounted) {
          checking.value = null;
        }
      }
    }

    Future<void> importModel() async {
      if (busy.value || checking.value != null) {
        return;
      }
      busy.value = true;
      failure.value = null;
      try {
        final prop = await pick();
        if (prop != null && context.mounted) {
          revision.value++;
          rejected.value = null;
          add(prop);
        }
      } catch (error) {
        // 选择、校验和写入的技术错误已由导入服务在各阶段记录。
        if (context.mounted) {
          failure.value = error is FormatException
              ? 'props_invalid'
              : 'props_import_error';
        }
      } finally {
        if (context.mounted) {
          busy.value = false;
        }
      }
    }

    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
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
                    RevericButton.secondary(
                      key: const ValueKey('director-prop-import'),
                      icon: RevericIcons.upload,
                      label: tr(context, 'props_import'),
                      size: RevericButtonSize.compact,
                      loading: busy.value,
                      onPressed: enabled ? importModel : null,
                    ),
                    const SizedBox(height: RevericSpacing.xs),
                    Text(
                      tr(context, failure.value ?? 'props_import_hint'),
                      style: typo.uiTiny.copyWith(
                        color: failure.value == null
                            ? colors.textMuted
                            : colors.error,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: RevericSpacing.sm),
              if (snapshot.hasError)
                RevericPlaceholder.error(
                  compact: true,
                  title: tr(context, 'props_list_error'),
                  action: RevericButton.text(
                    label: tr(context, 'retry'),
                    onPressed: () => revision.value++,
                  ),
                )
              else if (matches == null)
                const LinearProgressIndicator()
              else if (matches.isEmpty)
                RevericPlaceholder.empty(
                  compact: true,
                  icon: RevericIcons.cube,
                  title: tr(
                    context,
                    query.isEmpty ? 'props_local_empty' : 'no_match',
                  ),
                ),
            ],
          ),
        ),
        if (matches != null)
          SliverList.builder(
            itemCount: matches.length,
            itemBuilder: (context, i) {
              final prop = matches[i];
              final size = prop.size.map(_formatDim).join(' × ');
              return Padding(
                padding: const EdgeInsets.only(bottom: RevericSpacing.xs),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PresetCard(
                      key: ValueKey('director-prop:${prop.geometry}'),
                      title: prop.name,
                      tooltip: prop.name,
                      icon: RevericIcons.cube,
                      description: checking.value == prop
                          ? tr(context, 'loading')
                          : '$size m',
                      selected: false,
                      onTap: enabled ? () => reuse(prop) : null,
                    ),
                    if (rejected.value == prop)
                      Text(
                        tr(context, 'local_prop_reuse_failed'),
                        style: typo.uiTiny.copyWith(color: colors.error),
                      ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }
}
