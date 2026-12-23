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
//   .agents/rules/hooks.md
//   .agents/rules/state-management.md
//   .agents/rules/design-system.md

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_placeholder.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/map_studio_models.dart';
import '../../../shared/models/novel_workspace.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/providers/map_studio_providers.dart';
import '../../../shared/providers/maps_providers.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/map/image_map_canvas.dart';
import '../../../shared/widgets/md/reveric_markdown_editor.dart';
import '../../../shared/widgets/media_asset_image.dart';
import '../../../shared/widgets/story_progress_panel.dart';
import '../../pages/entry_editor_page.dart';
import '../../widgets/characters_panel.dart';
import '../../widgets/compendium_panel.dart';
import '../../widgets/foreshadowings_panel.dart';
import '../../widgets/maps_panel.dart';
import '../../widgets/outlines_panel.dart';
import '../../widgets/document_folder_browser.dart';
import '../../widgets/entity_graph_panel.dart';
import '../../widgets/production_media_preview.dart';
import '../../widgets/section_scaffold.dart';
import '../../widgets/sheet.dart';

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
    void show(String title, Widget body) => _showDetail(
      context,
      title.trim().isEmpty ? context.t(LocaleKeys.commonUntitled) : title,
      body,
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
                onRead: (entry) =>
                    show(entry.title, _text(context, entry.content)),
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
          onRead: edit == null
              ? (profile) => show(profile.name, _character(context, profile))
              : null,
        );
      case NovelWorkspaceSection.outlines:
        return MobileOutlinesPanel(
          work: work,
          onCreate: edit?.onCreate,
          onImport: edit?.onImportOutline,
          onRead: edit == null
              ? (draft) => show(
                  draft.title,
                  _text(
                    context,
                    [
                      draft.content,
                      for (final beat in draft.beats)
                        '## ${beat.title}\n\n${beat.content}',
                    ].join('\n\n'),
                  ),
                )
              : null,
        );
      case NovelWorkspaceSection.foreshadowings:
        return MobileForeshadowingsPanel(
          work: work,
          databasePath: edit?.databasePath,
          onCreate: edit?.onCreate,
          onRead: edit == null
              ? (item) => show(
                  item.title,
                  _text(
                    context,
                    _fields(context, {
                      LocaleKeys.commonSetup: item.setup,
                      LocaleKeys.commonPayoff: item.payoff,
                    }),
                  ),
                )
              : null,
        );
      case NovelWorkspaceSection.items:
        return MobileCompendiumPanel(
          work: work,
          onCreate: edit?.onCreateEntry,
          onRead: edit == null
              ? (item) => show(
                  item.title,
                  _withPhotos(context, item.content, [
                    for (final photo in item.photos ?? const <SubjectPhoto>[])
                      photo.assetId,
                  ]),
                )
              : null,
        );
      case NovelWorkspaceSection.maps:
        return MobileMapsPanel(
          work: work,
          databasePath: edit?.databasePath,
          onCreate: edit?.onCreate,
          onReadMap: edit == null
              ? (map) => show(map.name, _MapPreview(work: work, map: map))
              : null,
          onReadLocation: edit == null
              ? (place) => show(
                  place.name,
                  _withPhotos(context, place.description, [
                    for (final photo in place.photos ?? const <SubjectPhoto>[])
                      photo.assetId,
                  ]),
                )
              : null,
        );
      default:
        throw ArgumentError.value(section, 'section');
    }
  }

  Widget _character(BuildContext context, CharacterProfile profile) {
    final text = _fields(context, {
      LocaleKeys.historyFieldIdentity: profile.identity,
      LocaleKeys.historyFieldAge: profile.age,
      LocaleKeys.workspaceCharacterAliasesLabel: profile.aliases.join(' · '),
      LocaleKeys.workspaceCharacterTagsLabel: profile.tags.join(' · '),
      LocaleKeys.workspaceCharacterSectionBiography: profile.biography,
      LocaleKeys.workspaceCharacterAppearanceLabel: profile.appearance,
      LocaleKeys.workspaceCharacterDescriptionLabel: profile.description,
      LocaleKeys.workspaceCharacterPersonalityLabel: profile.personality,
      LocaleKeys.workspaceCharacterBehaviorTagsLabel: [
        for (final item in profile.behaviorTags)
          '${item.context} · ${item.tag}',
      ].join('\n\n'),
      LocaleKeys.historyFieldMotivation: profile.motivation,
      LocaleKeys.historyFieldArc: profile.arc,
      LocaleKeys.workspaceCharacterCurrentStateLabel: profile.currentState,
    });
    return _withPhotos(context, text, {
      ?profile.avatarAssetId,
      for (final photo in profile.photos ?? const <SubjectPhoto>[])
        photo.assetId,
    });
  }

  String _fields(BuildContext context, Map<String, String> fields) => [
    for (final field in fields.entries)
      if (field.value.trim().isNotEmpty)
        '## ${context.t(field.key)}\n\n${field.value}',
  ].join('\n\n');

  Widget _text(BuildContext context, String content) => RevericMarkdownPreview(
    data: content.trim().isEmpty
        ? context.t(LocaleKeys.mobileEditorEntryNoContent)
        : content,
  );

  Widget _withPhotos(BuildContext context, String body, Iterable<String> ids) {
    final photos = ids.where((id) => id.trim().isNotEmpty).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (photos.isNotEmpty)
          Wrap(
            spacing: RevericSpacing.md,
            runSpacing: RevericSpacing.md,
            children: [
              for (final id in photos) _Photo(work: work, assetId: id),
            ],
          ),
        if (body.trim().isNotEmpty || photos.isEmpty) _text(context, body),
      ],
    );
  }
}

void _showDetail(BuildContext context, String title, Widget body) {
  showMobileSheet<void>(
    context: context,
    builder: (context) => MobileSheetScaffold(
      header: MobileSheetHeader.closable(
        title: title,
        onClose: () => Navigator.of(context).pop(),
      ),
      child: SingleChildScrollView(
        padding: mobileSectionListPadding,
        child: body,
      ),
    ),
  );
}

class _Photo extends ConsumerWidget {
  const _Photo({required this.work, required this.assetId});
  final WorkRef work;
  final String assetId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asset = (source: work.source, assetId: assetId);
    final image = ref.watch(mediaAssetFileProvider(asset));
    if (image == null) {
      return const SizedBox.shrink();
    }
    return InkWell(
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => MobileAssetPreviewPage(asset: asset, work: work),
        ),
      ),
      child: Image(
        image: ResizeImage(image, width: 256),
        width: RevericSizes.touchTargetSize * 2,
        height: RevericSizes.touchTargetSize * 2,
        fit: BoxFit.cover,
      ),
    );
  }
}

class _MapPreview extends HookConsumerWidget {
  const _MapPreview({required this.work, required this.map});
  final WorkRef work;
  final NovelMap map;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = useValueNotifier<String?>(null);
    final settings = MapStudioSettings.fromMap(map.settings);
    final target = (work: work, mapId: map.id);
    final image = settings.hasImage
        ? ref.watch(
            mapImageBytesProvider((target: target, version: settings.version)),
          )
        : null;
    final locations = ref.watch(locationsProvider(work));
    final markers = ref.watch(mapLocationsProvider(target));
    final byId = {
      for (final location in locations.value ?? const <Location>[])
        location.id: location,
    };
    return ValueListenableBuilder(
      valueListenable: selected,
      child: map.description.isEmpty
          ? null
          : RevericMarkdownPreview(data: map.description),
      builder: (context, selectedId, description) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?description,
          if (image?.hasError == true || locations.hasError || markers.hasError)
            RevericPlaceholder.error(
              title: context.t(LocaleKeys.commonLoadFailed),
            )
          else if (image?.isLoading == true ||
              locations.isLoading ||
              markers.isLoading)
            const Center(child: CircularProgressIndicator())
          else if (image?.value != null)
            AspectRatio(
              aspectRatio: 1,
              child: ImageMapCanvas(
                map: map,
                settings: settings,
                imageBytes: image?.value,
                mapLocations: markers.requireValue,
                locationById: byId,
                selectedLocationId: selectedId,
                onSelectionChanged: (id) => selected.value = id,
              ),
            ),
          for (final marker in markers.value ?? const <MapLocation>[])
            if (byId[marker.locationId] case final place?)
              ListTile(
                title: Text(place.name),
                selected: selectedId == place.id,
                onTap: () => selected.value = place.id,
                subtitle: selectedId == place.id
                    ? Text(place.description)
                    : null,
              ),
        ],
      ),
    );
  }
}
