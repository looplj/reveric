// 职责: 移动端创作首页 — 选择小说/短剧/图像/视频输入一句话或上传素材直接开创作，并列出最近作品快捷入口。
// 关联文件:
//   lib/mobile/app.dart
//   lib/mobile/pages/workspace_editor_page.dart
//   lib/mobile/pages/settings_page.dart
//   lib/mobile/providers/tab_providers.dart
//   lib/shared/services/home_quick_create.dart
//   lib/shared/widgets/home/mode_switcher.dart
//   lib/shared/widgets/home/start_composer.dart
//   lib/shared/widgets/home/recent_work_card.dart
//   lib/mobile/widgets/plugin_pages.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
//   assets/translations/en/library.json
//   assets/translations/zh-CN/library.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
//   .agents/rules/i18n.md

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/localization/app_localization.dart';
import '../../shared/localization/locale_keys.dart';
import '../../shared/logger/app_logger.dart';
import '../../shared/models/ai_provider.dart' show AiModelOption;
import '../../shared/models/novel.dart';
import '../../shared/models/production/media.dart' show MediaException;
import '../../shared/models/work_ref.dart';
import '../../shared/providers/novel_providers.dart';
import '../../shared/providers/production_media.dart';
import '../../shared/services/home_quick_create.dart';
import '../../shared/theme/theme.dart';
import '../../shared/widgets/annual_report/entry.dart';
import '../../shared/widgets/home/mode_switcher.dart';
import '../../shared/widgets/home/recent_work_card.dart';
import '../../shared/widgets/home/start_composer.dart';
import '../providers/tab_providers.dart';
import '../widgets/model_selector.dart';
import '../widgets/plugin_pages.dart';
import 'settings_page.dart';
import 'workspace_editor_page.dart';

final _log = AppLogger.forModule('MobileHome');
const int _mobileRecentLimit = 4;

class MobileHomePage extends HookConsumerWidget {
  const MobileHomePage({super.key, this.pickAttachments});

  final HomeAttachmentPickerCallback? pickAttachments;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final mode = useState(HomeCreationMode.novel);
    final novelsAsync = ref.watch(novelsProvider(localSource));
    final recentWorks = novelsAsync.maybeWhen(
      data: (list) => list.active
          .sortedForShelf(LibrarySortOrder.updated)
          .take(_mobileRecentLimit)
          .toList(),
      orElse: () => const <Novel>[],
    );

    Future<bool> handleSubmit(
      HomeCreationMode targetMode,
      String idea,
      List<HomeStartAttachment> attachments, {
      AiModelOption? model,
      String? reasoningEffort,
    }) async {
      final commands = ref.read(novelCommandsProvider(localSource));
      final queries = ref.read(novelQueriesProvider(localSource));
      final mediaLibrary = ref.read(mediaLibraryServiceProvider);
      final messenger = ScaffoldMessenger.of(context);
      final navigator = Navigator.of(context);
      final orchestrator = HomeQuickCreateOrchestrator(
        commands,
        importCanvasMedia: ({required novelId, required mediaFiles}) =>
            importHomeCanvasMedia(
              novelId: novelId,
              mediaFiles: mediaFiles,
              queries: queries,
              mediaLibrary: mediaLibrary,
            ),
      );
      final untitledNovelTitle = context.t(LocaleKeys.libraryUntitledNovel);
      final defaultScreenplayTitle = context.t(
        LocaleKeys.homeDefaultScreenplayTitle,
      );
      final defaultCanvasTitle = context.t(
        LocaleKeys.libraryDefaultCanvasTitle,
      );
      final kickoffTitle = homeCreationModeLabel(context, targetMode);
      final failedMessage = context.t(LocaleKeys.libraryCreateNovelFailed);
      final mediaFailedMessage = context.t(LocaleKeys.mediaImportFailed);
      try {
        final launch = await orchestrator.create(
          mode: targetMode,
          idea: idea,
          attachments: attachments,
          model: model,
          reasoningEffort: reasoningEffort,
          untitledNovelTitle: untitledNovelTitle,
          defaultScreenplayTitle: defaultScreenplayTitle,
          defaultCanvasTitle: defaultCanvasTitle,
          kickoffTitle: kickoffTitle,
        );
        final created = await queries.getWork(localWorkRef(launch.novelId));
        if (!context.mounted) {
          return true;
        }
        if (created == null) {
          messenger.showSnackBar(SnackBar(content: Text(failedMessage)));
          return false;
        }
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => MobileWorkspaceEditorPage(
              novel: created,
              initialChatKickoffPrompt: launch.kickoffPrompt,
              initialChatKickoffTitle: launch.kickoffTitle,
              initialChatHandoff: launch.handoff,
              openChatOnEntry: launch.openChatOnEntry,
            ),
          ),
        );
        return true;
      } catch (error, stackTrace) {
        _log.error(
          'home quick create failed mode=${targetMode.name}',
          error: error,
          stackTrace: stackTrace,
        );
        if (!context.mounted) {
          return false;
        }
        final message = error is MediaException
            ? mediaFailedMessage
            : failedMessage;
        messenger.showSnackBar(SnackBar(content: Text(message)));
        return false;
      }
    }

    void openWork(Novel work) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MobileWorkspaceEditorPage(novel: work),
        ),
      );
    }

    final prefix = context.t(LocaleKeys.homeStartHeadlinePrefix);
    final suffix = context.t(LocaleKeys.homeStartHeadlineSuffix);

    return Scaffold(
      backgroundColor: colors.canvas,
      body: SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            RevericSpacing.x3l,
            RevericSpacing.x3l,
            RevericSpacing.x3l,
            RevericSpacing.x5l,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  RevericIcon(
                    RevericIcons.auto_awesome,
                    size: 22,
                    color: colors.accentAmber,
                  ),
                  const SizedBox(width: RevericSpacing.sm),
                  Expanded(
                    child: Text(
                      suffix.isEmpty ? prefix : '$prefix $suffix',
                      style: typo.heading2.copyWith(color: colors.textPrimary),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: RevericSpacing.xl),
              HomeModeSwitcher(
                mode: mode.value,
                onChanged: (next) => mode.value = next,
                compact: true,
                expand: true,
              ),
              const SizedBox(height: RevericSpacing.x2l),
              HomeStartComposer(
                mode: mode.value,
                onSubmit: handleSubmit,
                onOpenModelSettings: () =>
                    showMobileSettingsPage(context, 'providers'),
                modelSelectorBuilder: (models, _) => MobileModelSelector.pill(
                  models: models.availableModels,
                  selectedId: models.displayed?.id,
                  selectedEffort: models.selectedEffort,
                  onSelectModel: models.select,
                  onSelectEffort: models.selectWithEffort,
                ),
                desktop: false,
                pickAttachments: pickAttachments,
              ),
              const AnnualReportEntry(seasonal: true),
              const MobilePluginPageShelf(),
              if (recentWorks.isNotEmpty) ...[
                const SizedBox(height: RevericSpacing.x4l),
                Row(
                  children: [
                    Text(
                      context.t(LocaleKeys.homeRecentWorks),
                      style: typo.uiSemibold.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                    const Spacer(),
                    InkWell(
                      onTap: () {
                        ref
                            .read(mobileWorksKindProvider.notifier)
                            .set(mode.value.contentKind);
                        ref
                            .read(mobileTabIndexProvider.notifier)
                            .set(MobileTab.works);
                      },
                      borderRadius: BorderRadius.circular(RevericRadius.small),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: RevericSpacing.xs,
                          vertical: RevericSpacing.xxs,
                        ),
                        child: Text(
                          context.t(LocaleKeys.homeViewAll),
                          style: typo.uiSmall.copyWith(color: colors.textMuted),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: RevericSpacing.md),
                for (var i = 0; i < recentWorks.length; i++) ...[
                  if (i > 0) const SizedBox(height: RevericSpacing.sm),
                  HomeRecentWorkCard(
                    work: recentWorks[i],
                    onTap: () => openWork(recentWorks[i]),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}
