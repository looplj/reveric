// 职责: 为桌面工作区底栏提供当前集的制片统计（计划时长、段数、完成数）。
// 关联文件:
//   lib/desktop/widgets/workspace/novel_workspace_panel.dart
//   lib/shared/widgets/screenplay/chrome.dart
//   lib/shared/providers/storyboard.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../models/work_ref.dart';
import '../../database/app_database.dart' show Novel;
import '../../database/novel_content_database.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/screenplay.dart';
import '../../providers/screenplay_providers.dart';
import '../../providers/screenplay_workspace_state_provider.dart';
import '../../providers/storyboard.dart';
import '../../theme/theme.dart';
import '../screenplay/chrome.dart';

class ProductionStatusItems extends ConsumerWidget {
  const ProductionStatusItems({super.key, required this.novel});

  final Novel novel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final episodeId = ref
        .watch(
          screenplayWorkspaceStateControllerProvider(localWorkRef(novel.id)),
        )
        .episodeId;
    if (episodeId == null) {
      return const SizedBox.shrink();
    }
    final clips =
        ref
            .watch(
              storyboardShotsProvider((
                work: localWorkRef(novel.id),
                episodeId: episodeId,
              )),
            )
            .value ??
        const <ProductionClipRow>[];
    final scenes =
        ref
            .watch(screenplayScenesProvider(localWorkRef(novel.id), episodeId))
            .value ??
        const <ScreenplaySceneSummary>[];
    final planned = clips.fold<int>(0, (sum, c) => sum + (c.durationMs ?? 0));
    return Wrap(
      spacing: RevericSpacing.lg,
      runSpacing: RevericSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ScreenplayStatusItem(
          icon: RevericIcons.movie_outlined,
          label: context.t(
            LocaleKeys.productionStatusPlanned,
            namedArgs: {'seconds': '${(planned / 1000).round()}'},
          ),
        ),
        ScreenplayStatusItem(
          icon: RevericIcons.category_outlined,
          label: context.t(
            LocaleKeys.productionStatusCount,
            namedArgs: {
              'count': '${clips.length}',
              'scenes': '${scenes.length}',
            },
          ),
        ),
        ScreenplayStatusItem(
          icon: RevericIcons.checklist_rounded,
          label: context.t(
            LocaleKeys.productionStatusDone,
            namedArgs: {
              'done': '${clips.where((c) => c.adoptedAssetId != null).length}',
              'count': '${clips.length}',
            },
          ),
        ),
      ],
    );
  }
}
