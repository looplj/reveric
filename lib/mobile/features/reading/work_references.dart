// 职责: 在小说和剧本中共用资料面板；有编辑动作时打开编辑器，否则展示只读详情。
// 关联文件:
//   lib/mobile/pages/novel_editor_page.dart
//   lib/mobile/features/screenplay/shared_content.dart
//   lib/mobile/widgets/document_folder_browser.dart
//   lib/mobile/widgets/entity_graph_panel.dart
//   lib/shared/widgets/story_progress_panel.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/mobile.json
//   assets/translations/zh-CN/mobile.json
//   assets/translations/en/workspace.json
//   assets/translations/zh-CN/workspace.json
//   assets/translations/en/history.json
//   assets/translations/zh-CN/history.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/state-management.md
//   .agents/rules/design-system.md

import 'package:material_ui/material_ui.dart';

import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/novel_workspace.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/story_progress_panel.dart';
import '../../pages/character_editor_page.dart';
import '../../pages/entry_editor_page.dart';
import '../../pages/foreshadowing_editor_page.dart';
import '../../pages/location_editor_page.dart';
import '../../pages/outline_editor_page.dart';
import '../../widgets/characters_panel.dart';
import '../../widgets/compendium_panel.dart';
import '../../widgets/foreshadowings_panel.dart';
import '../../widgets/maps_panel.dart';
import '../../widgets/outlines_panel.dart';
import '../../widgets/document_folder_browser.dart';
import '../../widgets/entity_graph_panel.dart';
import '../map/studio_page.dart';

const mobileReferenceSections = {
  NovelWorkspaceSection.characters: LocaleKeys.workspaceCharacters,
  NovelWorkspaceSection.lore: LocaleKeys.workspaceLore,
  NovelWorkspaceSection.outlines: LocaleKeys.workspaceOutlines,
  NovelWorkspaceSection.foreshadowings: LocaleKeys.workspaceForeshadowings,
  NovelWorkspaceSection.items: LocaleKeys.workspaceSidebarCompendium,
  NovelWorkspaceSection.maps: LocaleKeys.workspaceMaps,
  NovelWorkspaceSection.materials: LocaleKeys.workspaceMaterials,
  NovelWorkspaceSection.entity_graph: LocaleKeys.workspaceEntityGraph,
  NovelWorkspaceSection.story_progress: LocaleKeys.workspaceStoryProgress,
};

/// 只在可编辑工作区提供。新建和导入沿用各工作区标题栏的动作。
class MobileReferenceActions {
  const MobileReferenceActions({
    required this.databasePath,
    required this.onCreate,
    required this.onCreateEntry,
    required this.onOpenGraph,
    required this.onRegisterDocumentCreate,
    this.onImportOutline,
  });

  final String databasePath;
  final VoidCallback onCreate;
  final ValueChanged<MobileEditorSection> onCreateEntry;
  final VoidCallback onOpenGraph;
  final ValueChanged<Future<void> Function()?> onRegisterDocumentCreate;
  final VoidCallback? onImportOutline;
}

class MobileWorkReferences extends StatelessWidget {
  const MobileWorkReferences({
    super.key,
    required this.work,
    required this.section,
    this.actions,
    this.isScreenplay = false,
  });

  final WorkRef work;
  final NovelWorkspaceSection section;
  final MobileReferenceActions? actions;
  final bool isScreenplay;

  @override
  Widget build(BuildContext context) {
    final edit = actions;
    void open(String id) => openMobileReference(
      context,
      work,
      section,
      id,
      isScreenplay: isScreenplay,
    );

    switch (section) {
      case NovelWorkspaceSection.entity_graph:
        return MobileEntityGraphPanel(work: work, onCreate: edit?.onCreate);
      case NovelWorkspaceSection.story_progress:
        return StoryProgressPanel(
          work: work,
          readOnly: edit == null,
          padding: isScreenplay
              ? const EdgeInsets.all(RevericSpacing.x2l)
              : const EdgeInsets.fromLTRB(
                  RevericSpacing.x2l,
                  RevericSpacing.x2l,
                  RevericSpacing.x2l,
                  RevericSpacing.x4l,
                ),
        );
      case NovelWorkspaceSection.lore:
      case NovelWorkspaceSection.materials:
        final kind = section == NovelWorkspaceSection.lore
            ? MobileEditorSection.lore
            : MobileEditorSection.materials;
        return edit == null
            ? MobileDocumentFolderBrowser.readOnly(
                key: ValueKey((work, section)),
                novelId: work.workId,
                source: work.source,
                section: kind,
                onRead: (entry) => open(entry.id),
              )
            : MobileDocumentFolderBrowser(
                key: ValueKey((work, section)),
                novelId: work.workId,
                section: kind,
                onRegisterCreate: edit.onRegisterDocumentCreate,
              );
      case NovelWorkspaceSection.characters:
        return MobileCharactersPanel(
          work: work,
          isScreenplay: isScreenplay,
          onCreate: edit?.onCreate,
          onOpenGraph: edit?.onOpenGraph,
          onRead: edit == null ? (profile) => open(profile.id) : null,
        );
      case NovelWorkspaceSection.outlines:
        return MobileOutlinesPanel(
          work: work,
          onCreate: edit?.onCreate,
          onImport: edit?.onImportOutline,
          onRead: edit == null ? (draft) => open(draft.documentId) : null,
        );
      case NovelWorkspaceSection.foreshadowings:
        return MobileForeshadowingsPanel(
          work: work,
          databasePath: edit?.databasePath,
          onCreate: edit?.onCreate,
          onRead: edit == null ? (item) => open(item.id) : null,
        );
      case NovelWorkspaceSection.items:
        return MobileCompendiumPanel(
          work: work,
          onCreate: edit?.onCreateEntry,
          onRead: edit == null
              ? (item) =>
                    openMobileReference(context, work, switch (item.type) {
                      'skill' => NovelWorkspaceSection.skills,
                      'faction' => NovelWorkspaceSection.factions,
                      'creature' => NovelWorkspaceSection.creatures,
                      _ => NovelWorkspaceSection.items,
                    }, item.id)
              : null,
        );
      case NovelWorkspaceSection.maps:
        return MobileMapsPanel(
          work: work,
          databasePath: edit?.databasePath,
          onCreate: edit?.onCreate,
          onReadMap: edit == null ? (map) => open(map.id) : null,
          onReadLocation: edit == null
              ? (place) => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => MobileLocationEditorPage(
                      source: work.source,
                      novelId: work.workId,
                      locationId: place.id,
                    ),
                  ),
                )
              : null,
        );
      default:
        throw ArgumentError.value(section, 'section');
    }
  }
}

/// 列表与对话引用共用入口。路由只传来源和条目身份，详情页持续订阅对应电脑的数据。
Future<void> openMobileReference(
  BuildContext context,
  WorkRef work,
  NovelWorkspaceSection section,
  String id, {
  bool isScreenplay = false,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => switch (section) {
      NovelWorkspaceSection.characters => MobileCharacterEditorPage(
        source: work.source,
        novelId: work.workId,
        characterId: id,
        isScreenplay: isScreenplay,
      ),
      NovelWorkspaceSection.outlines => MobileOutlineEditorPage(
        work: work,
        outlineId: id,
      ),
      NovelWorkspaceSection.foreshadowings =>
        MobileForeshadowingEditorPage.readOnly(work: work, foreshadowingId: id),
      NovelWorkspaceSection.maps => MobileMapStudioPage.readOnly(
        work: work,
        mapId: id,
      ),
      _ => MobileEntryEditorPage(
        source: work.source,
        novelId: work.workId,
        entryId: id,
        section: switch (section) {
          NovelWorkspaceSection.lore => MobileEditorSection.lore,
          NovelWorkspaceSection.materials => MobileEditorSection.materials,
          NovelWorkspaceSection.skills => MobileEditorSection.skills,
          NovelWorkspaceSection.items => MobileEditorSection.items,
          NovelWorkspaceSection.factions => MobileEditorSection.factions,
          NovelWorkspaceSection.creatures => MobileEditorSection.creatures,
          _ => throw ArgumentError.value(section, 'section'),
        },
      ),
    },
  ),
);
