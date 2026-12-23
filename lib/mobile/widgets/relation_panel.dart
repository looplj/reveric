// 职责: 为移动关系列表、详情与证据跳转提供弹层和页面导航外壳。
// 关联文件:
//   lib/shared/providers/novel_providers.dart
//   lib/shared/providers/screenplay_providers.dart
//   lib/shared/widgets/relation/providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/relation.json
//   assets/translations/zh-CN/relation.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/entity_graph.json
//   assets/translations/zh-CN/entity_graph.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/state-management.md
import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../shared/components/reveric_button.dart';
import '../../shared/entity_graph/entity_list_section.dart';
import '../../shared/localization/app_localization.dart';
import '../../shared/localization/locale_keys.dart';
import '../../shared/logger/app_logger.dart';
import '../../shared/models/work_ref.dart';
import '../../shared/providers/novel_providers.dart';
import '../../shared/providers/screenplay_providers.dart';
import '../../shared/providers/workspace_capabilities.dart';
import '../../shared/theme/theme.dart';
import '../../shared/widgets/relation/detail.dart';
import '../../shared/widgets/relation/list_region.dart';
import '../features/screenplay/editor_page.dart';
import '../features/screenplay/scene_editor.dart';
import '../pages/chapter_editor_page.dart';
import 'reference_detail.dart';
import 'sheet.dart';

final _log = AppLogger.forModule('MobileRelationPanel');

class RelationEntityPickerButton extends StatelessWidget {
  const RelationEntityPickerButton({
    super.key,
    required this.work,
    required this.onSelected,
  });
  final WorkRef work;
  final ValueChanged<String> onSelected;
  @override
  Widget build(BuildContext context) => RevericButton.text(
    label: context.t(LocaleKeys.entityGraphBrowseEntities),
    onPressed: () => showMobileSheet<void>(
      context: context,
      builder: (sheetContext) => MobileSheetScaffold(
        expand: true,
        header: MobileSheetHeader.closable(
          title: context.t(LocaleKeys.entityGraphBrowseEntities),
          onClose: () => Navigator.of(sheetContext).pop(),
        ),
        child: _EntityPickerContent(
          work: work,
          onSelected: (id) {
            Navigator.of(sheetContext).pop();
            onSelected(id);
          },
        ),
      ),
    ),
  );
}

class _EntityPickerContent extends ConsumerWidget {
  const _EntityPickerContent({required this.work, required this.onSelected});
  final WorkRef work;
  final ValueChanged<String> onSelected;
  @override
  Widget build(BuildContext context, WidgetRef ref) => EntityListSection(
    work: work,
    edges: const [],
    characters: ref.watch(characterProfilesProvider(work)).value ?? const [],
    factions:
        ref.watch(itemsProvider((work: work, type: 'faction'))).value ??
        const [],
    skills:
        ref.watch(itemsProvider((work: work, type: 'skill'))).value ?? const [],
    items:
        ref.watch(itemsProvider((work: work, type: 'item'))).value ?? const [],
    creatures:
        ref.watch(itemsProvider((work: work, type: 'creature'))).value ??
        const [],
    selectedEntityKey: null,
    onEntitySelected: onSelected,
  );
}

Future<void> showRelationListSheet(
  BuildContext context,
  WorkRef work,
  String entityKey,
  Map<String, String> names,
) => showMobileSheet<void>(
  context: context,
  builder: (_) =>
      _RelationSheet(work: work, entityKey: entityKey, names: names),
);

class _RelationSheet extends ConsumerWidget {
  const _RelationSheet({
    required this.work,
    required this.entityKey,
    required this.names,
  });
  final WorkRef work;
  final String entityKey;
  final Map<String, String> names;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void evidence(String kind, String id) =>
        _openEvidence(context, ref, work, kind, id);
    return MobileSheetScaffold(
      expand: true,
      header: MobileSheetHeader.closable(
        title: context.t(
          LocaleKeys.entityGraphRelationsOf,
          namedArgs: {
            'name': names[entityKey] ?? context.t(LocaleKeys.commonUntitled),
          },
        ),
        onClose: () => Navigator.of(context).pop(),
      ),
      child: RelationListRegion(
        work: work,
        entityKey: entityKey,
        names: names,
        onOpenEvidence: evidence,
        onOpenDetail: (id) => showMobileSheet<void>(
          context: context,
          builder: (detailContext) => MobileSheetScaffold(
            expand: true,
            header: MobileSheetHeader.closable(
              title: context.t(LocaleKeys.relationType),
              onClose: () => Navigator.of(detailContext).pop(),
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(RevericSpacing.lg),
              child: RelationDetail(
                work: work,
                relationId: id,
                names: names,
                onOpenEvidence: evidence,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _openEvidence(
  BuildContext context,
  WidgetRef ref,
  WorkRef work,
  String kind,
  String id,
) async {
  Widget? page;
  try {
    final access = ref.read(workspaceCapabilitiesProvider(work.source));
    if (!access.canOpen || !access.online) {
      throw StateError('workspace.source_unavailable');
    }
    if (work.source != localSource) {
      if (kind == 'chapter') {
        await openReferenceChapter(context, work, id);
      } else if (kind == 'scene') {
        await openRemoteScreenplay(context, work, sceneId: id);
      }
      return;
    }
    final novel = await ref
        .read(novelQueriesProvider(work.source))
        .getWork(work);
    if (!context.mounted) {
      return;
    }
    if (novel == null || novel.id != work.workId) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.t(LocaleKeys.relationNotFound))),
      );
      return;
    }
    if (kind == 'chapter') {
      final queries = await ref.read(chapterQueriesProvider(work).future);
      final chapter = await queries.getChapterById((work: work, chapterId: id));
      final path = novel.contentDatabasePath;
      if (path == null || path.isEmpty) {
        throw StateError('workspace.work_unavailable');
      }
      if (chapter?.isChapter == true) {
        page = MobileChapterEditorPage(novel: novel, initialChapterId: id);
      }
    } else if (kind == 'scene') {
      final (structure, scenes) = await (
        ref.read(screenplayQueriesProvider(work).future),
        ref.read(screenplaySceneQueriesProvider(work).future),
      ).wait;
      final location = await structure.getSceneLocation(work, id);
      if (location != null) {
        final episode = (work: work, episodeId: location.episodeId);
        final scene = (await scenes.watchScenes(episode).first)
            .where((s) => s.id == id)
            .firstOrNull;
        if (scene != null) {
          page = MobileScreenplaySceneEditorPage(novel: novel, scene: scene);
        }
      }
    }
  } catch (error, stackTrace) {
    _log.error(
      'Failed to open evidence work=${work.workId} kind=$kind id=$id',
      error: error,
      stackTrace: stackTrace,
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.t(LocaleKeys.commonLoadFailed))),
      );
    }
    return;
  }
  if (!context.mounted) {
    return;
  }
  if (page == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(context.t(LocaleKeys.relationEvidenceDeleted))),
    );
    return;
  }
  final theme = RevericTheme.of(context);
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => RevericTheme(data: theme, child: page!),
    ),
  );
}
