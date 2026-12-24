// 职责: 在剧本工作区复用作品资料面板，按编辑能力注册新建入口。
// 关联文件:
//   lib/mobile/features/screenplay/editor_page.dart
//   lib/mobile/features/reading/work_references.dart
//   lib/mobile/widgets/compendium_panel.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/workspace.json
//   assets/translations/zh-CN/workspace.json
//   assets/translations/en/mobile.json
//   assets/translations/zh-CN/mobile.json
//   assets/translations/en/entity_graph.json
//   assets/translations/zh-CN/entity_graph.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/state-management.md
//   .agents/rules/design-system.md
//   .agents/rules/error-handling.md

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/database/app_database.dart';
import '../../../shared/database/novel_content_database.dart'
    show locationTypeWorld;
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/logger/app_logger.dart';
import '../../../shared/models/novel_workspace.dart';
import '../../../shared/models/screenplay_workspace_state.dart';
import '../../../shared/providers/maps_providers.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/widgets/relation_edit_dialog.dart';
import '../../pages/character_editor_page.dart';
import '../../pages/foreshadowing_editor_page.dart';
import '../../widgets/compendium_panel.dart';
import '../../pages/entry_editor_page.dart';
import '../../pages/location_editor_page.dart';
import '../reading/work_references.dart';
import 'support.dart';

final _log = AppLogger.forModule('MobileScreenplaySharedContent');

extension MobileScreenplaySection on ScreenplayWorkspaceSection {
  NovelWorkspaceSection get novelSection => switch (this) {
    ScreenplayWorkspaceSection.overview => NovelWorkspaceSection.overview,
    ScreenplayWorkspaceSection.script =>
      NovelWorkspaceSection.screenplay_script,
    ScreenplayWorkspaceSection.outline =>
      NovelWorkspaceSection.screenplay_outline,
    ScreenplayWorkspaceSection.scenes =>
      NovelWorkspaceSection.screenplay_scenes,
    ScreenplayWorkspaceSection.video => NovelWorkspaceSection.storyboard,
    ScreenplayWorkspaceSection.assets => NovelWorkspaceSection.media_assets,
    ScreenplayWorkspaceSection.characters => NovelWorkspaceSection.characters,
    ScreenplayWorkspaceSection.foreshadowings =>
      NovelWorkspaceSection.foreshadowings,
    ScreenplayWorkspaceSection.lore => NovelWorkspaceSection.lore,
    ScreenplayWorkspaceSection.compendium => NovelWorkspaceSection.items,
    ScreenplayWorkspaceSection.maps => NovelWorkspaceSection.maps,
    ScreenplayWorkspaceSection.materials => NovelWorkspaceSection.materials,
    ScreenplayWorkspaceSection.entity_graph =>
      NovelWorkspaceSection.entity_graph,
    ScreenplayWorkspaceSection.story_progress =>
      NovelWorkspaceSection.story_progress,
  };
}

/// 返回共享分区对应的新建文案 key；无新建入口的分区返回 null。
String? mobileScreenplayCreateLabelKey(ScreenplayWorkspaceSection section) {
  return switch (section) {
    ScreenplayWorkspaceSection.characters => LocaleKeys.workspaceNewCharacter,
    ScreenplayWorkspaceSection.foreshadowings =>
      LocaleKeys.workspaceNewForeshadowing,
    ScreenplayWorkspaceSection.lore => MobileEditorSection.lore.newLabelKey,
    ScreenplayWorkspaceSection.compendium =>
      LocaleKeys.workspaceNewCompendiumEntry,
    ScreenplayWorkspaceSection.maps => LocaleKeys.mapEditorCreateWorldTitle,
    ScreenplayWorkspaceSection.materials =>
      MobileEditorSection.materials.newLabelKey,
    ScreenplayWorkspaceSection.entity_graph =>
      LocaleKeys.entityGraphAddRelation,
    _ => null,
  };
}

class MobileScreenplaySharedContent extends HookConsumerWidget {
  const MobileScreenplaySharedContent({
    super.key,
    required this.novel,
    required this.selection,
    required this.registerCreate,
  });

  final Novel novel;
  final MobileScreenplaySelection selection;
  final void Function(
    ScreenplayWorkspaceSection section,
    Future<void> Function()? handler,
  )
  registerCreate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final section = selection.state.section;
    final work = selection.work;
    final canEdit = selection.canEdit;
    final documentCreate = useRef<Future<void> Function()?>(null);
    final creating = useState(false);
    final simple = switch (section) {
      ScreenplayWorkspaceSection.lore => MobileEditorSection.lore,
      ScreenplayWorkspaceSection.materials => MobileEditorSection.materials,
      _ => null,
    };

    void openGraph() {
      selection.update(
        selection.state.copyWith(
          section: ScreenplayWorkspaceSection.entity_graph,
        ),
      );
    }

    Future<void> create({MobileEditorSection? compendiumSection}) async {
      if (creating.value) {
        return;
      }
      creating.value = true;
      try {
        if (section == ScreenplayWorkspaceSection.entity_graph) {
          await RelationEditDialog.show(context, work: work);
          return;
        }
        if (simple?.isDocument == true) {
          final handler = documentCreate.value;
          if (handler == null) {
            throw StateError(
              'Document folder create handler is not registered',
            );
          }
          await handler();
          return;
        }
        final Widget editor;
        if (section == ScreenplayWorkspaceSection.characters) {
          final defaultName = context.t(LocaleKeys.workspaceNewCharacter);
          final id = await (await ref.read(
            characterCommandsProvider(work).future,
          )).createCharacterProfile(defaultName: defaultName);
          editor = MobileCharacterEditorPage(
            novelId: novel.id,
            characterId: id,
            onOpenGraph: openGraph,
            isScreenplay: true,
          );
        } else if (section == ScreenplayWorkspaceSection.foreshadowings) {
          final defaultTitle = context.t(LocaleKeys.workspaceNewForeshadowing);
          final commands = await ref.read(
            foreshadowingCommandsProvider(work).future,
          );
          final id = await commands.create(work, defaultTitle: defaultTitle);
          editor = MobileForeshadowingEditorPage(
            novelId: novel.id,
            databasePath: novel.contentDatabasePath!,
            foreshadowingId: id,
          );
        } else if (section == ScreenplayWorkspaceSection.maps) {
          final defaultName = context.t(LocaleKeys.mobileEditorNewWorld);
          final commands = await ref.read(mapCommandsProvider(work).future);
          final id = await commands.createLocationWithDefaultName(
            work,
            defaultName: defaultName,
            type: locationTypeWorld,
          );
          editor = MobileLocationEditorPage(novelId: novel.id, locationId: id);
        } else if (section == ScreenplayWorkspaceSection.compendium) {
          final entrySection =
              compendiumSection ??
              await showMobileCompendiumCreateSheet(context);
          if (entrySection == null || !context.mounted) {
            return;
          }
          final defaultTitle = context.t(entrySection.newLabelKey);
          final commands = await ref.read(itemCommandsProvider(work).future);
          final id = await commands.createItem(
            work,
            type: entrySection.typeValue,
            defaultTitle: defaultTitle,
          );
          editor = MobileEntryEditorPage(
            novelId: novel.id,
            section: entrySection,
            entryId: id,
          );
        } else {
          throw StateError('Unsupported create screenplay section: $section');
        }
        if (context.mounted) {
          await Navigator.of(
            context,
          ).push<void>(MaterialPageRoute(builder: (_) => editor));
        }
      } catch (error, stackTrace) {
        _log.error(
          'Create screenplay workspace entry failed: ${section.name}',
          error: error,
          stackTrace: stackTrace,
        );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.t(LocaleKeys.commonSaveFailed))),
          );
        }
      } finally {
        if (context.mounted) {
          creating.value = false;
        }
      }
    }

    final createRef = useRef<Future<void> Function()>(create);
    createRef.value = create;
    final registerCreateRef = useRef(registerCreate);
    registerCreateRef.value = registerCreate;
    useEffect(() {
      if (!canEdit || mobileScreenplayCreateLabelKey(section) == null) {
        return null;
      }
      Future<void> dispatch() => createRef.value();
      registerCreateRef.value(section, dispatch);
      return () => registerCreateRef.value(section, null);
    }, [section, canEdit]);

    return MobileWorkReferences(
      work: work,
      section: section.novelSection,
      isScreenplay: true,
      actions: canEdit
          ? MobileReferenceActions(
              databasePath: novel.contentDatabasePath!,
              onCreate: create,
              onCreateEntry: (entrySection) =>
                  unawaited(create(compendiumSection: entrySection)),
              onOpenGraph: openGraph,
              onRegisterDocumentCreate: (handler) =>
                  documentCreate.value = handler,
            )
          : null,
    );
  }
}
