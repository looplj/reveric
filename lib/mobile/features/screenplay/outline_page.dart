// 职责: 移动端剧本大纲 — 编辑当前集大纲正文（Logline/Synopsis/Theme/Arcs），维护当前集的结构规划。
// 关联文件:
//   lib/mobile/features/screenplay/editor_page.dart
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
import '../../../shared/widgets/md/reveric_markdown_editor.dart';
import '../../../shared/widgets/screenplay/outline_editor.dart';
import '../../../shared/widgets/screenplay/loading.dart';
import 'support.dart';

class MobileScreenplayOutlinePage extends ConsumerWidget {
  const MobileScreenplayOutlinePage({
    super.key,
    required this.novel,
    required this.registerFlush,
    this.readOnlyOutline,
  });

  final Novel novel;
  final String? readOnlyOutline;

  /// 大纲编辑器挂载时交回它的落盘函数，宿主在切走前调用；卸载时传 null。
  final ValueChanged<Future<void> Function()?> registerFlush;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Widget empty() => MobileScreenplayEmpty(
      icon: RevericIcons.edit_note_outlined,
      label: context.t(LocaleKeys.screenplayNoOutline),
    );
    Widget card(Widget child) => SingleChildScrollView(
      padding: const EdgeInsets.all(RevericSpacing.md),
      child: SizedBox(
        width: double.infinity,
        child: MobileScreenplayCard(child: child),
      ),
    );

    if (readOnlyOutline case final text?) {
      return text.trim().isEmpty
          ? empty()
          : card(RevericMarkdownPreview(data: text));
    }
    final work = localWorkRef(novel.id);
    final episodeId = ref
        .watch(screenplayWorkspaceStateControllerProvider(work))
        .episodeId;
    if (episodeId == null) {
      return empty();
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

    return card(
      ScreenplayOutlineEditor(
        key: ValueKey(target),
        target: target,
        outline: episode.outline,
        minHeight: 400,
        registerFlush: registerFlush,
      ),
    );
  }
}
