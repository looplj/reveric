// 职责: 桌面剧本大纲区域 — 编辑当前集大纲正文（Logline/Synopsis/Theme/Arcs），维护当前集的结构规划。
// 关联文件:
//   lib/desktop/widgets/workspace/novel_workspace_panel.dart
//   lib/shared/widgets/screenplay/outline_editor.dart
//   lib/shared/providers/screenplay_providers.dart
//   lib/shared/providers/screenplay_workspace_state_provider.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/state-management.md
//   .agents/rules/design-system.md

import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/components/reveric_placeholder.dart';
import '../../../shared/database/app_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/providers/screenplay_providers.dart';
import '../../../shared/providers/screenplay_workspace_state_provider.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/screenplay/outline_editor.dart';
import '../../../shared/widgets/screenplay/loading.dart';
import '../../../shared/widgets/screenplay/chrome.dart';

class ScreenplayOutlineRegion extends ConsumerWidget {
  const ScreenplayOutlineRegion({
    super.key,
    required this.novel,
    required this.registerFlush,
  });

  final Novel novel;

  /// 大纲编辑器挂载时交回它的落盘函数，宿主页在切走前调用；卸载时传 null。
  final ValueChanged<Future<void> Function()?> registerFlush;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final work = localWorkRef(novel.id);
    final workspace = ref.watch(
      screenplayWorkspaceStateControllerProvider(work),
    );
    final episodeId = workspace.episodeId;

    if (episodeId == null) {
      return ScreenplayEmptyState(
        title: context.t(LocaleKeys.screenplayNoOutline),
      );
    }
    final target = (work: work, episodeId: episodeId);
    final result = ref.watch(screenplayEpisodeProvider(work, episodeId));
    final episode = result.value;
    if (episode == null || episode.id != episodeId) {
      if (result.isLoading) {
        return const ScreenplayLoading();
      }
      return Center(
        child: RevericPlaceholder.error(
          title: context.t(LocaleKeys.commonLoadFailed),
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        RevericSpacing.x5l,
        RevericSpacing.x4l,
        RevericSpacing.x5l,
        64,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: RevericSizes.screenplayOutlineMaxWidth,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenplayOutlineEditor(
                key: ValueKey(target),
                target: target,
                outline: episode.outline,
                minHeight: 480,
                registerFlush: registerFlush,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
