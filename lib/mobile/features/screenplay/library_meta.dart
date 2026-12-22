// 职责: 在移动书架的作品网格里渲染剧本的季 / 集 / 场统计文字。
// 关联文件:
//   lib/mobile/pages/library_page.dart
//   lib/shared/providers/screenplay_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/library.json
//   assets/translations/zh-CN/library.json
// 遵循的 Rules:
//   .agents/rules/state-management.md
//   .agents/rules/design-system.md

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/novel.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/providers/screenplay_providers.dart';
import '../../../shared/theme/theme.dart';

/// 剧本没有字数，网格卡把小说的「万字」那一行换成季 / 集 / 场。
/// 只订阅统计投影，书架不用为每一季加载包含大纲的分集列表。
class MobileScreenplayMetaLabel extends ConsumerWidget {
  const MobileScreenplayMetaLabel({
    super.key,
    this.source = localSource,
    required this.novel,
  });

  final SourceRef source;
  final Novel novel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final work = (source: source, workId: novel.id);
    final root = ref.watch(screenplayRootProvider(work));
    final screenplay = root.value;
    var meta = '';
    if (screenplay != null) {
      final counts = ref.watch(
        screenplayCountsProvider((work: work, screenplayId: screenplay.id)),
      );
      final overview = ref.watch(
        screenplayOverviewProvider(work, screenplay.id),
      );
      final totals = counts.value;
      final stats = overview.value;
      if (totals != null && stats != null) {
        meta = [
          if (totals.seasonCount > 1)
            context.t(
              LocaleKeys.screenplaySeasonCount,
              namedArgs: {'count': '${totals.seasonCount}'},
            ),
          context.t(
            LocaleKeys.screenplayEpisodeCount,
            namedArgs: {'count': '${totals.episodeCount}'},
          ),
          context.t(
            LocaleKeys.screenplaySceneCount,
            namedArgs: {'count': '${stats.sceneCount}'},
          ),
        ].join(' · ');
      } else if (counts.hasError || overview.hasError) {
        meta = context.t(LocaleKeys.libraryWorkspaceLoadFailed);
      }
    } else if (root.hasError || root.hasValue) {
      meta = context.t(LocaleKeys.libraryWorkspaceLoadFailed);
    }
    // 加载中保持空串：网格格子高度是算出来的，这一行必须占位不塌。
    return Text(
      meta,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: typo.uiTiny.copyWith(color: colors.textMuted),
    );
  }
}
