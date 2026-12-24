// 职责: 移动端剧本工作区，编辑和只读模式共用季集选择、分区导航、聊天与制作入口。
// 关联文件:
//   lib/mobile/pages/workspace_editor_page.dart
//   lib/mobile/features/screenplay/script_page.dart
//   lib/mobile/features/production/workspace_page.dart
//   lib/shared/providers/screenplay_providers.dart
//   lib/shared/providers/screenplay_workspace_state_provider.dart
//   lib/mobile/pages/novel_chat_page.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/assets.json
//   assets/translations/zh-CN/assets.json
//   assets/translations/en/mobile.json
//   assets/translations/zh-CN/mobile.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/workspace.json
//   assets/translations/zh-CN/workspace.json
//   assets/translations/en/library.json
//   assets/translations/zh-CN/library.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/state-management.md
//   .agents/rules/design-system.md
//   .agents/rules/performance.md

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/components/reveric_placeholder.dart';
import '../../../shared/database/app_database.dart';
import '../../../shared/database/novel_content_database.dart'
    show ScreenplayEpisodeRow, ScreenplaySeasonRow;
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/screenplay_workspace_state.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/providers/remote_reading.dart';
import '../../../shared/providers/screenplay_providers.dart';
import '../../../shared/providers/workspace_capabilities.dart';
import '../../../shared/providers/screenplay_workspace_state_provider.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/screenplay/loading.dart';
import '../../pages/novel_chat_page.dart';
import '../../widgets/section_chips.dart';
import '../../widgets/workspace_header.dart';
import '../production/asset_library_page.dart';
import '../production/workspace_page.dart';
import 'production_entry.dart';
import 'shared_content.dart';
import 'episode_picker_sheet.dart';
import 'outline_page.dart';
import 'overview.dart';
import 'scenes_page.dart';
import 'script_page.dart';
import 'support.dart';

@visibleForTesting
const mobileScreenplaySectionLabelKeys = <ScreenplayWorkspaceSection, String>{
  ScreenplayWorkspaceSection.overview: LocaleKeys.screenplayOverview,
  ScreenplayWorkspaceSection.script: LocaleKeys.screenplayScript,
  ScreenplayWorkspaceSection.characters: LocaleKeys.workspaceCharacters,
  ScreenplayWorkspaceSection.foreshadowings: LocaleKeys.workspaceForeshadowings,
  ScreenplayWorkspaceSection.scenes: LocaleKeys.screenplayScenes,
  ScreenplayWorkspaceSection.video: LocaleKeys.productionTitle,
  ScreenplayWorkspaceSection.assets: LocaleKeys.assetLibraryTitle,
  ScreenplayWorkspaceSection.lore: LocaleKeys.workspaceLore,
  ScreenplayWorkspaceSection.outline: LocaleKeys.screenplayOutline,
  ScreenplayWorkspaceSection.compendium: LocaleKeys.workspaceSidebarCompendium,
  ScreenplayWorkspaceSection.maps: LocaleKeys.workspaceMaps,
  ScreenplayWorkspaceSection.materials: LocaleKeys.workspaceMaterials,
  ScreenplayWorkspaceSection.entity_graph:
      LocaleKeys.workspaceSidebarEntityGraph,
  ScreenplayWorkspaceSection.story_progress: LocaleKeys.workspaceStoryProgress,
};

/// 远程引用只携带作品和场次或集的 ID，不触碰本机剧本的工作区选择。
Future<void> openRemoteScreenplay(
  BuildContext context,
  WorkRef work, {
  String? sceneId,
  String? episodeId,
  bool outline = false,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => Consumer(
      builder: (context, ref, _) {
        Widget failure() => Scaffold(
          appBar: AppBar(),
          body: Center(
            child: RevericPlaceholder.error(
              title: context.t(LocaleKeys.commonLoadFailed),
            ),
          ),
        );
        final current = ref.watch(novelProvider(work));
        if (current.hasError || (current.hasValue && current.value == null)) {
          return failure();
        }
        final novel = current.value;
        final loading = Scaffold(
          appBar: AppBar(),
          body: const ScreenplayLoading(),
        );
        if (novel == null) {
          return loading;
        }
        var episode = episodeId;
        if (sceneId != null && episode == null) {
          final details = ref.watch(
            remoteSceneDetailsProvider((work: work, sceneId: sceneId)),
          );
          if (details.hasError || (details.hasValue && details.value == null)) {
            return failure();
          }
          if (!details.hasValue) {
            return loading;
          }
          episode = details.requireValue!.episodeId;
        }
        return MobileScreenplayEditorPage(
          novel: novel,
          source: work.source,
          canEdit: false,
          initialSelection: ScreenplayWorkspaceState(
            section: outline
                ? ScreenplayWorkspaceSection.outline
                : ScreenplayWorkspaceSection.script,
            episodeId: episode,
            sceneId: sceneId,
            isHydrated: false,
          ),
        );
      },
    ),
  ),
);

class MobileScreenplayEditorPage extends HookConsumerWidget {
  const MobileScreenplayEditorPage({
    super.key,
    required this.novel,
    this.source = localSource,
    this.canEdit = true,
    this.initialSelection,
  });

  final Novel novel;
  final SourceRef source;
  final bool canEdit;
  final ScreenplayWorkspaceState? initialSelection;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final work = (source: source, workId: novel.id);
    final colors = RevericTheme.colorsOf(context);
    final path = novel.contentDatabasePath;
    final reading = useState(
      initialSelection ?? ScreenplayWorkspaceState.initial(),
    );
    final flushRef = useRef<Future<void> Function()?>(null);
    final createHandlers = useRef(
      <ScreenplayWorkspaceSection, Future<void> Function()>{},
    );
    final allowPop = useState(false);

    if (canEdit && (path == null || path.isEmpty)) {
      return Scaffold(
        backgroundColor: colors.canvas,
        body: Center(
          child: Text(context.t(LocaleKeys.libraryWorkspaceLoadFailed)),
        ),
      );
    }

    final current = canEdit
        ? AsyncData<Novel?>(novel)
        : ref.watch(novelProvider(work));
    final root = ref.watch(screenplayRootProvider(work));
    final screenplayId = root.value?.id;
    final seasonRows = screenplayId == null
        ? const AsyncData(<ScreenplaySeasonRow>[])
        : ref.watch(screenplaySeasonsProvider(work, screenplayId));
    final episodeRows = screenplayId == null
        ? const AsyncData(<ScreenplayEpisodeRow>[])
        : ref.watch(screenplayEpisodesOfScreenplayProvider(work, screenplayId));
    final provider = screenplayWorkspaceStateControllerProvider(work);
    // 持久化选择会打开本机内容库。只读模式仅在当前页面记住选择。
    final workspace = canEdit ? ref.watch(provider) : reading.value;
    final seasons = seasonRows.value ?? const <ScreenplaySeasonRow>[];
    final episodes = episodeRows.value ?? const <ScreenplayEpisodeRow>[];
    final seasonId =
        workspace.seasonId ??
        episodes
            .where((e) => e.id == workspace.episodeId)
            .firstOrNull
            ?.seasonId;
    final season =
        seasons.where((row) => row.id == seasonId).firstOrNull ??
        (canEdit ? null : seasons.firstOrNull);
    final seasonEpisodes = episodes.where((row) => row.seasonId == season?.id);
    final episode =
        seasonEpisodes
            .where((row) => row.id == workspace.episodeId)
            .firstOrNull ??
        (canEdit ? null : seasonEpisodes.firstOrNull);
    final selection = MobileScreenplaySelection(
      work: work,
      canEdit: canEdit,
      state: canEdit
          ? workspace
          : ScreenplayWorkspaceState(
              section: workspace.section,
              seasonId: season?.id,
              episodeId: episode?.id,
              sceneId: workspace.episodeId == episode?.id
                  ? workspace.sceneId
                  : null,
              isHydrated: episodeRows.hasValue,
            ),
      update: (next) {
        if (canEdit) {
          ref.read(provider.notifier).update(next);
        } else {
          reading.value = next;
        }
      },
    );
    final peerName = ref.watch(sourceDisplayNameProvider(source));

    void registerCreate(
      ScreenplayWorkspaceSection section,
      Future<void> Function()? handler,
    ) {
      if (handler == null) {
        createHandlers.value.remove(section);
      } else {
        createHandlers.value[section] = handler;
      }
    }

    Future<bool> flush() async {
      if (!canEdit) {
        return true;
      }
      try {
        await flushRef.value?.call();
        await ref.read(provider.notifier).flush();
        return true;
      } catch (_) {
        return false;
      }
    }

    Future<void> close() async {
      if (!await flush() || !context.mounted) {
        return;
      }
      allowPop.value = true;
      await Future<void>.delayed(Duration.zero);
      if (context.mounted) {
        Navigator.of(context).maybePop();
      }
    }

    final section = workspace.section;
    final sections = mobileScreenplaySectionLabelKeys.keys.toList(
      growable: false,
    );
    final isEpisodeSection = const {
      ScreenplayWorkspaceSection.script,
      ScreenplayWorkspaceSection.outline,
      ScreenplayWorkspaceSection.scenes,
      ScreenplayWorkspaceSection.video,
    }.contains(section);
    final createLabelKey = canEdit
        ? mobileScreenplayCreateLabelKey(section)
        : null;

    Future<void> open(
      WidgetBuilder builder, {
      bool checkEpisode = false,
    }) async {
      if (canEdit && !await flush()) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.t(LocaleKeys.commonSaveFailed))),
          );
        }
        return;
      }
      if (!context.mounted ||
          (checkEpisode &&
              (ModalRoute.of(context)?.isCurrent != true ||
                  ref.read(provider).episodeId != episode?.id))) {
        return;
      }
      await Navigator.of(
        context,
      ).push<void>(MaterialPageRoute(builder: builder));
    }

    void openAssistant() => open(
      (_) => MobileNovelChatPage(
        work: work,
        restorePreferred: !canEdit,
        workspaceSection: canEdit ? null : section.novelSection,
        currentSeasonId: season?.id,
        currentEpisodeId: episode?.id,
        hasMultipleSeasons: seasons.length > 1,
      ),
    );

    void openProduction() {
      if (episode == null) {
        return;
      }
      open(
        (_) => MobileProductionWorkspacePage.episode(
          novel: novel,
          source: source,
          episodeId: episode.id,
          onReturnToScene: canEdit
              ? null
              : (id) {
                  if (context.mounted) {
                    selection.openScript(episode, sceneId: id);
                  }
                },
          seasonId: episode.seasonId,
          hasMultipleSeasons: seasons.length > 1,
        ),
        checkEpisode: canEdit,
      );
    }

    Widget content(Novel item) => switch (section) {
      ScreenplayWorkspaceSection.script when !canEdit && episode == null =>
        MobileScreenplayEmpty(
          icon: RevericIcons.description_outlined,
          label: context.t(LocaleKeys.screenplayNoScenes),
        ),
      ScreenplayWorkspaceSection.overview => MobileScreenplayOverview(
        novel: item,
        screenplayId: screenplayId,
        selection: selection,
        seasons: seasons,
        episodes: episodes,
      ),
      ScreenplayWorkspaceSection.script => MobileScreenplayScriptPage(
        novel: item,
        selection: selection,
        registerFlush: (value) => flushRef.value = value,
        onOpenAssistant: openAssistant,
      ),
      ScreenplayWorkspaceSection.outline => MobileScreenplayOutlinePage(
        novel: item,
        registerFlush: (value) => flushRef.value = value,
        readOnlyOutline: canEdit ? null : episode?.outline ?? '',
      ),
      ScreenplayWorkspaceSection.scenes => MobileScreenplayScenesPage(
        novel: item,
        selection: selection,
      ),
      ScreenplayWorkspaceSection.video => switch (episode) {
        final row? => MobileEpisodeProductionEntry(
          episode: (work: work, episodeId: row.id),
          onOpen: openProduction,
        ),
        null when !selection.state.isHydrated => const ScreenplayLoading(),
        null => Center(child: Text(context.t(LocaleKeys.storyboardNoEpisode))),
      },
      ScreenplayWorkspaceSection.assets => MobileAssetLibraryView(work: work),
      _ => MobileScreenplaySharedContent(
        key: ValueKey(section),
        novel: item,
        selection: selection,
        registerCreate: registerCreate,
      ),
    };

    Widget body() {
      final item = current.value;
      final data = [current, root, seasonRows, episodeRows];
      if (data.any((v) => v.hasError && !v.hasValue) ||
          (canEdit && root.hasValue && screenplayId == null) ||
          (current.hasValue && item == null) ||
          (!canEdit &&
              root.hasValue &&
              seasonRows.hasValue &&
              episodeRows.hasValue &&
              workspace.episodeId != null &&
              workspace.episodeId != episode?.id)) {
        return Center(
          child: RevericPlaceholder.error(
            title: context.t(
              canEdit
                  ? LocaleKeys.libraryWorkspaceLoadFailed
                  : LocaleKeys.commonLoadFailed,
            ),
          ),
        );
      }
      if (item == null || data.any((v) => !v.hasValue)) {
        return const ScreenplayLoading();
      }
      final subtitle = [
        ?peerName,
        if (!canEdit) context.t(LocaleKeys.commonReadOnly),
        if (isEpisodeSection && episode != null) ...[
          if (seasons.length > 1 && season != null)
            mobileSeasonLabel(context, season),
          mobileEpisodeLabel(context, episode),
        ] else if (canEdit)
          context.t(mobileScreenplaySectionLabelKeys[section]!),
      ].join(' · ');
      return Column(
        children: [
          MobileWorkspaceHeader(
            title: item.title,
            subtitle: subtitle,
            onBack: close,
            onTitleTap: isEpisodeSection && screenplayId != null
                ? () => showMobileScreenplayEpisodePicker(
                    context,
                    novel: item,
                    screenplayId: screenplayId,
                    onFlush: flush,
                    selection: selection,
                  )
                : null,
            actions: [
              if (createLabelKey != null)
                RevericIconButton(
                  icon: RevericIcons.add,
                  tooltip: context.t(createLabelKey),
                  onPressed: () {
                    final handler = createHandlers.value[section];
                    if (handler != null) {
                      unawaited(handler());
                    }
                  },
                ),
              if (episode != null &&
                  section != ScreenplayWorkspaceSection.video)
                RevericIconButton(
                  icon: RevericIcons.flow_arrow,
                  tooltip: context.t(LocaleKeys.productionOpenWorkspace),
                  onPressed: openProduction,
                ),
              RevericIconButton(
                icon: RevericIcons.auto_awesome,
                tooltip: context.t(
                  canEdit
                      ? LocaleKeys.aiSessionModeChat
                      : LocaleKeys.mobileEditorAiAssistant,
                ),
                onPressed: openAssistant,
              ),
            ],
          ),
          MobileSectionChips(
            labels: [
              for (final key in mobileScreenplaySectionLabelKeys.values)
                context.t(key),
            ],
            selectedIndex: sections.indexOf(section),
            onSelect: (index) async {
              final next = sections[index];
              if (next == section || !await flush() || !context.mounted) {
                return;
              }
              final latest = canEdit ? ref.read(provider) : selection.state;
              selection.update(latest.copyWith(section: next));
            },
          ),
          Expanded(child: content(item)),
        ],
      );
    }

    return PopScope(
      canPop: !canEdit || allowPop.value,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          close();
        }
      },
      child: Scaffold(
        backgroundColor: colors.canvas,
        body: SafeArea(
          bottom: !canEdit && section != ScreenplayWorkspaceSection.script,
          child: body(),
        ),
      ),
    );
  }
}
