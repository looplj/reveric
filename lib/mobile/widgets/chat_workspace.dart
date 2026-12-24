// 职责: 将聊天中的工作区跳转和本机组件接到已打开的作品，不让面板传递数据库路径。
// 关联文件:
//   lib/mobile/pages/novel_chat_page.dart
//   lib/mobile/widgets/mobile_ai_mode.dart
//   lib/mobile/widgets/chat_message_item.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/localization/app_localization.dart';
import '../../shared/localization/locale_keys.dart';
import '../../shared/logger/app_logger.dart';
import '../../shared/models/content_kind.dart';
import '../../shared/models/novel.dart';
import '../../shared/models/novel_workspace.dart';
import '../../shared/models/screenplay_workspace_state.dart';
import '../../shared/models/work_ref.dart';
import '../../shared/providers/screenplay_workspace_state_provider.dart';
import '../../shared/providers/workspace_navigation_provider.dart';
import '../../shared/utils/route_pop.dart';
import '../features/cover_studio/apply_cover.dart';
import '../features/cover_studio/studio_page.dart';
import '../features/map/studio_page.dart';
import '../features/screenplay/editor_page.dart';
import '../pages/chapter_editor_page.dart';
import '../pages/character_editor_page.dart';
import '../pages/entry_editor_page.dart';
import '../pages/foreshadowing_editor_page.dart';
import '../pages/outline_editor_page.dart';
import 'mobile_ai_mode.dart';

final _log = AppLogger.forModule('MobileChatWorkspace');

extension MobileChatWorkspace on Novel {
  bool canOpenChat(WorkRef work) =>
      work.source != localSource || hasContentDatabase;

  MobileAiNovelContext chatContext(
    WorkRef work, {
    required ({String? id, String? title, int? number}) chapter,
    required ({String? seasonId, String? episodeId, bool hasMultipleSeasons})
    episode,
    NovelWorkspaceSection? workspaceSection,
  }) => MobileAiNovelContext(
    source: work.source,
    novelId: work.workId,
    novelName: title,
    novelDescription: description,
    novelDraft: draft,
    chapterId: chapter.id,
    chapterTitle: chapter.title,
    chapterNumber: chapter.number,
    contentKind: contentKind,
    currentSeasonId: episode.seasonId,
    currentEpisodeId: episode.episodeId,
    hasMultipleSeasons: episode.hasMultipleSeasons,
    workspaceSection: workspaceSection,
  );

  Future<void> openChatMap(BuildContext context, String worldId) =>
      openMobileMapStudioPage(
        context,
        novelId: id,
        databasePath: contentDatabasePath!,
        worldId: worldId,
      );

  Future<void> openChatCover(BuildContext context, WidgetRef ref) =>
      openMobileCoverStudioPage(
        context,
        novel: this,
        databasePath: contentDatabasePath,
        onApply: (assetId) =>
            applyMobileNovelCover(context, ref, novel: this, assetId: assetId),
      );
}

/// 从对话资源卡片或最近改动打开当前作品的条目，远程沿用只读入口。
/// push 在本聊天页之上，返回即回到聊天页。移动端无落点的 section（作品简介/地图等）忽略。
Future<void> openChatWorkspaceResource(
  BuildContext context,
  WidgetRef ref,
  WorkRef work,
  Novel novel,
  WorkspaceNavigationRequest request,
) async {
  if (!request.appliesTo(work) ||
      novel.id != work.workId ||
      ModalRoute.of(context)?.isCurrent != true) {
    return;
  }
  final navigator = Navigator.of(context);
  final novelId = novel.id;
  final id = request.itemId;
  Widget? page;
  switch (request.section) {
    case NovelWorkspaceSection.chapters:
      if (id == null) {
        return;
      }
      page = MobileChapterEditorPage(
        source: work.source,
        novel: novel,
        initialChapterId: id,
      );
    case NovelWorkspaceSection.outlines:
      if (id == null) {
        return;
      }
      page = MobileOutlineEditorPage(work: work, outlineId: id);
    case NovelWorkspaceSection.characters:
      if (id == null) {
        return;
      }
      page = MobileCharacterEditorPage(
        source: work.source,
        novelId: novelId,
        characterId: id,
        isScreenplay: novel.contentKind == contentKindScreenplay,
      );
    case NovelWorkspaceSection.foreshadowings:
      if (id == null) {
        return;
      }
      page = work.source != localSource
          ? MobileForeshadowingEditorPage.readOnly(
              work: work,
              foreshadowingId: id,
            )
          : MobileForeshadowingEditorPage(
              novelId: novelId,
              databasePath: novel.contentDatabasePath!,
              foreshadowingId: id,
            );
    case NovelWorkspaceSection.lore:
    case NovelWorkspaceSection.materials:
    case NovelWorkspaceSection.skills:
    case NovelWorkspaceSection.items:
    case NovelWorkspaceSection.factions:
    case NovelWorkspaceSection.creatures:
      final section = _entrySectionFor(request.section);
      if (id == null || section == null) {
        return;
      }
      page = MobileEntryEditorPage(
        source: work.source,
        novelId: novelId,
        section: section,
        entryId: id,
      );
    // 移动端无对应独立编辑页（关系图/当前进展在小说编辑页内切分区，此处不 push）。
    case NovelWorkspaceSection.overview:
    case NovelWorkspaceSection.maps:
    case NovelWorkspaceSection.novel_description:
    case NovelWorkspaceSection.entity_graph:
    case NovelWorkspaceSection.story_progress:
    case NovelWorkspaceSection.canvas:
    case NovelWorkspaceSection.storyboard:
    case NovelWorkspaceSection.media_assets:
      return;
    case NovelWorkspaceSection.screenplay_script:
    case NovelWorkspaceSection.screenplay_outline:
    case NovelWorkspaceSection.screenplay_scenes:
      if (work.source != localSource) {
        if (id == null) {
          return;
        }
        return request.section == NovelWorkspaceSection.screenplay_outline
            ? openRemoteScreenplay(context, work, episodeId: id, outline: true)
            : openRemoteScreenplay(context, work, sceneId: id);
      }
      final provider = screenplayWorkspaceStateControllerProvider(work);
      final current = ref.read(provider);
      final section = switch (request.section) {
        NovelWorkspaceSection.screenplay_outline =>
          ScreenplayWorkspaceSection.outline,
        _ => ScreenplayWorkspaceSection.script,
      };
      // 大纲区按集寻址：id 是集 ID，写进 sceneId 会被 reconcile 丢掉。
      final isEpisodeTarget =
          request.section == NovelWorkspaceSection.screenplay_outline;
      if (isEpisodeTarget && id != null) {
        try {
          await ref.read(provider.notifier).openEpisodeOutline(id);
          if (context.mounted) {
            popIfRouteCurrent(context);
          }
        } catch (error, stackTrace) {
          _log.error(
            'episode outline navigation failed',
            error: error,
            stackTrace: stackTrace,
          );
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(context.t(LocaleKeys.commonLoadFailed))),
            );
          }
        }
        return;
      }
      ref
          .read(provider.notifier)
          .update(
            isEpisodeTarget
                ? current.copyWith(
                    section: section,
                    episodeId: id,
                    clearEpisodeId: id == null,
                  )
                : current.copyWith(
                    section: section,
                    sceneId: id,
                    clearSceneId: id == null,
                  ),
          );
      popIfRouteCurrent(context);
      return;
  }

  if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) {
    return;
  }
  await navigator.push(MaterialPageRoute<void>(builder: (_) => page!));
}

/// resourceType 已被还原为 [NovelWorkspaceSection]，此处再映射到移动端 entry 分区。
MobileEditorSection? _entrySectionFor(NovelWorkspaceSection section) =>
    switch (section) {
      NovelWorkspaceSection.lore => MobileEditorSection.lore,
      NovelWorkspaceSection.materials => MobileEditorSection.materials,
      NovelWorkspaceSection.skills => MobileEditorSection.skills,
      NovelWorkspaceSection.items => MobileEditorSection.items,
      NovelWorkspaceSection.factions => MobileEditorSection.factions,
      NovelWorkspaceSection.creatures => MobileEditorSection.creatures,
      _ => null,
    };
