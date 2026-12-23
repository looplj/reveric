// 职责: 统一手机小说工作区，按作品来源展示概览、章节与资料，并在可编辑时提供本机操作。
// 关联文件:
//   lib/mobile/features/reading/reading_page.dart
//   lib/mobile/features/reading/work_references.dart
//   lib/mobile/widgets/chapters_panel.dart
//   lib/mobile/widgets/overview_panel.dart
//   lib/mobile/pages/novel_chat_page.dart
//   assets/translations/en/assets.json
//   assets/translations/zh-CN/assets.json
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/mobile.json
//   assets/translations/zh-CN/mobile.json
//   assets/translations/en/workspace.json
//   assets/translations/zh-CN/workspace.json
//   assets/translations/en/editor.json
//   assets/translations/zh-CN/editor.json
//   assets/translations/en/agent_rule.json
//   assets/translations/zh-CN/agent_rule.json
//   assets/translations/en/entity_graph.json
//   assets/translations/zh-CN/entity_graph.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/library.json
//   assets/translations/zh-CN/library.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/state-management.md
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
//   .agents/rules/i18n.md
//   .agents/rules/file-access.md
import 'package:material_ui/material_ui.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../shared/widgets/novel_open_boundary.dart';
import '../../shared/database/novel_content_database.dart';
import '../../shared/localization/app_localization.dart';
import '../../shared/localization/locale_keys.dart';
import '../../shared/models/novel.dart';
import '../../shared/providers/maps_providers.dart' show mapCommandsProvider;
import '../../shared/models/work_ref.dart';
import '../../shared/providers/novel_providers.dart';
import '../../shared/services/ai/chat_session_controller.dart'
    show PendingChatHandoff;
import '../../shared/services/novel_write.dart';
import '../../shared/theme/theme.dart';
import '../../shared/utils/text_file_decoder.dart';
import '../../shared/widgets/relation_edit_dialog.dart';
import '../../shared/components/reveric_placeholder.dart';
import '../../shared/models/novel_workspace.dart';
import '../../shared/providers/workspace_capabilities.dart';
import '../features/reading/reading_page.dart';
import '../features/reading/work_references.dart';
import '../features/cover_studio/apply_cover.dart';
import '../features/cover_studio/studio_page.dart';
import '../services/document_import_orchestrator.dart';
import '../widgets/compendium_panel.dart';
import '../widgets/chapters_panel.dart';
import '../widgets/delete_confirm.dart';
import '../widgets/overview_panel.dart';
import '../widgets/section_chips.dart';
import '../widgets/workspace_header.dart';
import 'chapter_editor_page.dart';
import 'character_editor_page.dart';
import 'entry_editor_page.dart';
import 'foreshadowing_editor_page.dart';
import 'location_editor_page.dart';
import 'novel_agent_rule_manage_page.dart';
import 'novel_chat_page.dart';
import 'novel_create_page.dart';
import 'outline_editor_page.dart';
import '../../shared/widgets/chapter/volume_name_dialog.dart';
import '../../shared/components/reveric_dialog.dart';
import '../../shared/components/reveric_icon_button.dart';

export '../services/document_import_orchestrator.dart'
    show mobileTextDocumentImportTypeGroup;

const _sections = {
  NovelWorkspaceSection.overview: LocaleKeys.workspaceOverview,
  NovelWorkspaceSection.chapters: LocaleKeys.workspaceChapters,
  ...mobileReferenceSections,
};
final _sectionOrder = _sections.keys.toList(growable: false);

@visibleForTesting
final mobileNovelEditorSectionLabelKeys = _sections.values.toList(
  growable: false,
);

/// 章节分区标题栏新建菜单的可选项：新建章节 / 新建卷。
enum _ChapterCreateKind { chapter, volume }

String _textFileTitle(String fileName) {
  final dotIndex = fileName.lastIndexOf('.');
  return (dotIndex > 0 ? fileName.substring(0, dotIndex) : fileName).trim();
}

/// 简单分区（标题 + markdown 正文同一套表单）。返回 null 表示走独立面板/概览/章节。
MobileEditorSection? _documentSection(NovelWorkspaceSection section) =>
    switch (section) {
      NovelWorkspaceSection.lore => MobileEditorSection.lore,
      NovelWorkspaceSection.materials => MobileEditorSection.materials,
      _ => null,
    };

class MobileNovelEditorPage extends HookConsumerWidget {
  const MobileNovelEditorPage({
    super.key,
    required this.novel,
    this.source = localSource,
    this.canEdit = true,
    this.initialChatKickoffPrompt,
    this.initialChatKickoffTitle,
    this.initialChatHandoff,
    this.openChatOnEntry = false,
  });

  final Novel novel;
  final SourceRef source;
  final bool canEdit;
  WorkRef get work => (source: source, workId: novel.id);
  final String? initialChatKickoffPrompt;
  final String? initialChatKickoffTitle;
  final PendingChatHandoff? initialChatHandoff;

  /// 新建小说进入时打开全屏聊天，等待用户输入，不自动发送消息。
  final bool openChatOnEntry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!canEdit) {
      final current = ref.watch(novelProvider(work));
      if (current.value case final snapshot?) {
        return _EditorBody(novel: snapshot, work: work);
      }
      return Scaffold(
        appBar: AppBar(title: Text(novel.title)),
        body: Center(
          child: current.isLoading
              ? const CircularProgressIndicator()
              : RevericPlaceholder.error(
                  title: context.t(
                    current.hasError
                        ? LocaleKeys.commonLoadFailed
                        : LocaleKeys.editorNovelNotFound,
                  ),
                ),
        ),
      );
    }
    return NovelOpenBoundary(
      novelId: novel.id,
      child: HookConsumer(
        builder: (context, ref, _) => _buildContent(context, ref),
      ),
    );
  }

  Widget _buildContent(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    // 内容库路径：已有则直接复用，否则异步 ensure（建库 + 默认工作区）。
    final databasePath = useState<String?>(
      (novel.contentDatabasePath?.isNotEmpty ?? false)
          ? novel.contentDatabasePath
          : null,
    );
    useEffect(() {
      if (databasePath.value != null) {
        return null;
      }
      Future<void>(() async {
        final path = await ref
            .read(novelWriteServiceProvider)
            .ensureNovelContentDatabasePath(novel);
        if (context.mounted) {
          databasePath.value = path;
        }
      });
      return null;
    }, const []);

    final path = databasePath.value;
    final kickoffPrompt = initialChatKickoffPrompt?.trim();
    final hasKickoff = kickoffPrompt != null && kickoffPrompt.isNotEmpty;
    final kickoffLabel =
        initialChatKickoffTitle ?? context.t(LocaleKeys.libraryQuickStart);
    useEffect(() {
      if (path == null ||
          (initialChatHandoff == null && !openChatOnEntry && !hasKickoff)) {
        return null;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) {
          return;
        }
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => MobileNovelChatPage(
              work: work,
              handoff:
                  initialChatHandoff ??
                  (hasKickoff
                      ? PendingChatHandoff(
                          label: kickoffLabel,
                          content: kickoffPrompt,
                          initialText: kickoffPrompt,
                          autoSend: true,
                        )
                      : null),
            ),
          ),
        );
      });
      return null;
    }, [path, kickoffPrompt, openChatOnEntry, initialChatHandoff]);

    if (path == null) {
      return Scaffold(
        backgroundColor: colors.canvas,
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return _EditorBody(novel: novel, work: work, databasePath: path);
  }
}

/// 本机完成开库后传入可写路径，只读工作区只需要作品身份。
class _EditorBody extends HookConsumerWidget {
  const _EditorBody({
    required this.novel,
    required this.work,
    this.databasePath,
  });

  final Novel novel;
  final WorkRef work;
  final String? databasePath;
  bool get canEdit => databasePath != null;

  void _chat(
    BuildContext context,
    NovelWorkspaceSection section, {
    Chapter? chapter,
    PendingChatHandoff? handoff,
  }) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => MobileNovelChatPage(
          work: work,
          restorePreferred: !canEdit && handoff == null,
          handoff: handoff,
          workspaceSection: canEdit ? null : section,
          chapterId: chapter?.id,
          chapterTitle: chapter?.title,
          chapterNumber: chapter?.chapterNum,
        ),
      ),
    );
  }

  Future<void> _read(BuildContext context) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => MobileReadingPage(
        novelId: work.workId,
        source: work.source,
        novelTitle: novel.title,
        onOpenChat: (chapter) =>
            _chat(context, NovelWorkspaceSection.chapters, chapter: chapter),
      ),
    ),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final device = ref.watch(sourceDisplayNameProvider(work.source));
    final selectedSection = useState(NovelWorkspaceSection.overview);
    final pageController = usePageController();
    final documentCreateHandlers = useRef(
      <MobileEditorSection, Future<void> Function()>{},
    );

    void selectSection(NovelWorkspaceSection section) {
      if (section == selectedSection.value) {
        return;
      }
      selectedSection.value = section;
      pageController.animateToPage(
        _sectionOrder.indexOf(section),
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeInOutCubic,
      );
    }

    // 人物详情页里的「在关系图中查看」：弹回本页（本页之上可能叠有角色编辑页等
    // 路由，本页未必是栈底首个路由），再切到关系图分区。
    void openEntityGraphSection() {
      final selfRoute = ModalRoute.of(context);
      if (selfRoute != null) {
        Navigator.of(context).popUntil((route) => route == selfRoute);
      }
      selectSection(NovelWorkspaceSection.entity_graph);
    }

    // 各分区新建入口统一收到标题栏右上角；create + 进入编辑页在 page 层完成，
    // 各列表 panel 仅负责列表渲染与条目点击/删除。

    // 打开章节和进入阅读模式是两个独立入口。
    Future<void> openChapter(String chapterId) {
      return Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MobileChapterEditorPage(
            novel: novel,
            source: work.source,
            initialChapterId: chapterId,
          ),
        ),
      );
    }

    Future<void> createChapter() async {
      final commands = await ref.read(chapterCommandsProvider(work).future);
      final id = await commands.createChapter(work, title: '');
      if (!context.mounted) {
        return;
      }
      await openChapter(id);
    }

    Future<void> createVolume() async {
      final title = await showVolumeNameDialog(context);
      if (title == null || title.isEmpty) {
        return;
      }
      // 列表由 chapterTreeProvider stream 自动刷新，无需手动 invalidate。
      if (!context.mounted) {
        return;
      }
      final commands = await ref.read(chapterCommandsProvider(work).future);
      await commands.createVolume(work, title: title);
    }

    Future<void> createChapterInVolume(String volumeId) async {
      final commands = await ref.read(chapterCommandsProvider(work).future);
      final id = await commands.createChapter(
        work,
        parentId: volumeId,
        title: '',
      );
      if (!context.mounted) {
        return;
      }
      await openChapter(id);
    }

    Future<void> renameVolume(String volumeId) async {
      final target = (work: work, chapterId: volumeId);
      final queries = await ref.read(chapterQueriesProvider(work).future);
      final existing = await queries.getChapterById(target);
      if (existing == null || !context.mounted) {
        return;
      }
      final title = await showVolumeNameDialog(
        context,
        initialTitle: existing.title ?? '',
      );
      if (title == null || title.isEmpty) {
        return;
      }
      if (!context.mounted) {
        return;
      }
      final commands = await ref.read(chapterCommandsProvider(work).future);
      await commands.renameVolume(target, title);
    }

    Future<void> deleteVolume(String volumeId) async {
      final target = (work: work, chapterId: volumeId);
      final queries = await ref.read(chapterQueriesProvider(work).future);
      final existing = await queries.getChapterById(target);
      if (existing == null || !context.mounted) {
        return;
      }
      final confirmed = await showMobileDeleteConfirm(
        context,
        title: existing.displayTitle,
      );
      if (!confirmed) {
        return;
      }
      if (!context.mounted) {
        return;
      }
      final commands = await ref.read(chapterCommandsProvider(work).future);
      await commands.deleteChapter(target);
    }

    Future<void> showCreateChapterOrVolumeSheet() async {
      final colors = RevericTheme.colorsOf(context);
      final source = await showModalBottomSheet<_ChapterCreateKind>(
        context: context,
        backgroundColor: colors.surface,
        isScrollControlled: true,
        showDragHandle: true,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(RevericRadius.x2l),
          ),
        ),
        builder: (sheetContext) {
          final sheetColors = RevericTheme.colorsOf(sheetContext);
          final typo = RevericTheme.typographyOf(sheetContext);
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.only(bottom: RevericSpacing.x5l),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      RevericSpacing.x2l,
                      0,
                      RevericSpacing.x2l,
                      RevericSpacing.sm,
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        context.t(LocaleKeys.workspaceAddChapterOrVolume),
                        style: typo.uiSemibold.copyWith(
                          color: sheetColors.textPrimary,
                        ),
                      ),
                    ),
                  ),
                  ListTile(
                    leading: RevericIcon(
                      RevericIcons.description_outlined,
                      size: 20,
                      color: sheetColors.accent,
                    ),
                    title: Text(
                      context.t(LocaleKeys.workspaceNewChapter),
                      style: typo.ui.copyWith(color: sheetColors.textPrimary),
                    ),
                    onTap: () => Navigator.of(
                      sheetContext,
                    ).pop(_ChapterCreateKind.chapter),
                  ),
                  ListTile(
                    leading: RevericIcon(
                      RevericIcons.auto_stories_outlined,
                      size: 20,
                      color: sheetColors.accent,
                    ),
                    title: Text(
                      context.t(LocaleKeys.workspaceNewVolume),
                      style: typo.ui.copyWith(color: sheetColors.textPrimary),
                    ),
                    onTap: () => Navigator.of(
                      sheetContext,
                    ).pop(_ChapterCreateKind.volume),
                  ),
                ],
              ),
            ),
          );
        },
      );
      if (!context.mounted || source == null) {
        return;
      }
      switch (source) {
        case _ChapterCreateKind.chapter:
          await createChapter();
        case _ChapterCreateKind.volume:
          await createVolume();
      }
    }

    Future<void> createOutline() async {
      final title = context.t(LocaleKeys.workspaceNewOutline);
      final commands = await ref.read(outlineCommandsProvider(work).future);
      final id = await commands.create(work, defaultTitle: title);
      if (!context.mounted) {
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MobileOutlineEditorPage(work: work, outlineId: id),
        ),
      );
    }

    Future<void> createCharacter() async {
      final defaultName = context.t(LocaleKeys.workspaceNewCharacter);
      final id = await (await ref.read(
        characterCommandsProvider(work).future,
      )).createCharacterProfile(defaultName: defaultName);
      if (!context.mounted) {
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              MobileCharacterEditorPage(novelId: novel.id, characterId: id),
        ),
      );
    }

    Future<void> createForeshadowing() async {
      final defaultTitle = context.t(LocaleKeys.workspaceNewForeshadowing);
      final commands = await ref.read(
        foreshadowingCommandsProvider(work).future,
      );
      final id = await commands.create(work, defaultTitle: defaultTitle);
      if (!context.mounted) {
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MobileForeshadowingEditorPage(
            novelId: novel.id,
            databasePath: databasePath!,
            foreshadowingId: id,
          ),
        ),
      );
    }

    Future<void> createWorld() async {
      final defaultName = context.t(LocaleKeys.mobileEditorNewWorld);
      final commands = await ref.read(mapCommandsProvider(work).future);
      final id = await commands.createLocationWithDefaultName(
        work,
        defaultName: defaultName,
        type: locationTypeWorld,
        parentId: null,
      );
      if (!context.mounted) {
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              MobileLocationEditorPage(novelId: novel.id, locationId: id),
        ),
      );
    }

    Future<void> createSimpleEntry(MobileEditorSection section) async {
      final defaultTitle = context.t(section.newLabelKey);
      final String id;
      if (section.isDocument) {
        final commands = await ref.read(documentCommandsProvider(work).future);
        id = await commands.createDocument(
          work,
          type: section.typeValue,
          defaultTitle: defaultTitle,
        );
      } else {
        final commands = await ref.read(itemCommandsProvider(work).future);
        id = await commands.createItem(
          work,
          type: section.typeValue,
          defaultTitle: defaultTitle,
        );
      }
      if (!context.mounted) {
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MobileEntryEditorPage(
            novelId: novel.id,
            section: section,
            entryId: id,
          ),
        ),
      );
    }

    Future<void> importOutline() async {
      final files = await openFiles(
        acceptedTypeGroups: const [mobileTextDocumentImportTypeGroup],
      );
      if (!context.mounted || files.isEmpty) {
        return;
      }

      showRevericDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(child: CircularProgressIndicator()),
      );

      String? firstOutlineId;
      var importSucceeded = false;
      try {
        final fallbackTitle = context.t(LocaleKeys.workspaceNewOutline);
        final commands = await ref.read(outlineCommandsProvider(work).future);
        for (final file in files) {
          final title = _textFileTitle(file.name);
          final outlineTitle = title.isEmpty ? fallbackTitle : title;
          final outlineId = await commands.create(
            work,
            defaultTitle: outlineTitle,
            content: decodeImportedTextBytes(await file.readAsBytes()),
          );
          firstOutlineId ??= outlineId;
        }
        importSucceeded = true;
        if (!context.mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.t(
                LocaleKeys.workspaceImportResult,
                namedArgs: {'count': '${files.length}'},
              ),
            ),
          ),
        );
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(context.t(LocaleKeys.workspaceImportFailed)),
            ),
          );
        }
      } finally {
        if (context.mounted) {
          Navigator.of(context, rootNavigator: true).pop();
        }
      }

      // 全部导入成功后打开第一个大纲，其余按顺序保留在列表中。
      final targetOutlineId = firstOutlineId;
      if (importSucceeded && targetOutlineId != null && context.mounted) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                MobileOutlineEditorPage(work: work, outlineId: targetOutlineId),
          ),
        );
      }
    }

    void createSimpleOrDocument(MobileEditorSection section) {
      if (section.isDocument) {
        final create = documentCreateHandlers.value[section];
        if (create != null) {
          create();
          return;
        }
      }
      createSimpleEntry(section);
    }

    // 当前分区的新建入口与文案；概览无新建入口。
    final VoidCallback? onCreate;
    final String? createLabel;
    switch (selectedSection.value) {
      case NovelWorkspaceSection.chapters:
        onCreate = showCreateChapterOrVolumeSheet;
        createLabel = context.t(LocaleKeys.workspaceNewChapter);
      case NovelWorkspaceSection.characters:
        onCreate = createCharacter;
        createLabel = context.t(LocaleKeys.workspaceNewCharacter);
      case NovelWorkspaceSection.outlines:
        onCreate = createOutline;
        createLabel = context.t(LocaleKeys.workspaceNewOutline);
      case NovelWorkspaceSection.foreshadowings:
        onCreate = createForeshadowing;
        createLabel = context.t(LocaleKeys.workspaceNewForeshadowing);
      case NovelWorkspaceSection.items:
        onCreate = () async {
          final section = await showMobileCompendiumCreateSheet(context);
          if (section != null && context.mounted) {
            await createSimpleEntry(section);
          }
        };
        createLabel = context.t(LocaleKeys.workspaceNewCompendiumEntry);
      case NovelWorkspaceSection.maps:
        onCreate = createWorld;
        createLabel = context.t(LocaleKeys.mapEditorCreateWorldTitle);
      case NovelWorkspaceSection.entity_graph:
        // 关系图无独立条目；新建入口直接打开关系编辑对话框（复用共享 dialog）。
        onCreate = () => RelationEditDialog.show(context, work: work);
        createLabel = context.t(LocaleKeys.entityGraphAddRelation);
      default:
        final simple = _documentSection(selectedSection.value);
        if (simple != null) {
          onCreate = () => createSimpleOrDocument(simple);
          createLabel = context.t(simple.newLabelKey);
        } else {
          onCreate = null;
          createLabel = null;
        }
    }

    VoidCallback onCreateFor(NovelWorkspaceSection section) {
      return switch (section) {
        NovelWorkspaceSection.characters => createCharacter,
        NovelWorkspaceSection.outlines => createOutline,
        NovelWorkspaceSection.foreshadowings => createForeshadowing,
        NovelWorkspaceSection.maps => createWorld,
        NovelWorkspaceSection.entity_graph => () => RelationEditDialog.show(
          context,
          work: work,
        ),
        _ => () {
          final simple = _documentSection(section);
          if (simple != null) {
            createSimpleOrDocument(simple);
          }
        },
      };
    }

    Future<void> uploadCover() async {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (!context.mounted || picked == null) {
        return;
      }
      await applyMobileNovelCover(
        context,
        ref,
        novel: novel,
        localFilePath: picked.path,
        successKey: LocaleKeys.commonSaved,
      );
    }

    Widget sectionBodyFor(NovelWorkspaceSection section) {
      if (section == NovelWorkspaceSection.overview) {
        void openPrompt(String prompt, {bool autoSend = false}) => _chat(
          context,
          section,
          handoff: PendingChatHandoff(
            label: prompt,
            content: prompt,
            initialText: prompt,
            autoSend: autoSend,
          ),
        );
        return MobileOverviewPanel(
          novel: novel,
          work: work,
          onRead: () => _read(context),
          onOpenSection: selectSection,
          onOpenChat: () => _chat(context, section),
          onOpenChatWithPrompt: openPrompt,
          onContinueWriting: (prompt) => openPrompt(prompt, autoSend: true),
          actions: canEdit
              ? (
                  editNovel: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          MobileNovelCreatePage(existingNovel: novel),
                    ),
                  ),
                  openAgentRules: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => MobileNovelAgentRuleManagePage(
                        novel: novel,
                        databasePath: databasePath!,
                      ),
                    ),
                  ),
                  openCoverStudio: (currentNovel) => openMobileCoverStudioPage(
                    context,
                    novel: currentNovel,
                    databasePath: databasePath!,
                    onApply: (assetId) => applyMobileNovelCover(
                      context,
                      ref,
                      novel: currentNovel,
                      assetId: assetId,
                    ),
                  ),
                  uploadCover: uploadCover,
                )
              : null,
        );
      }
      if (section == NovelWorkspaceSection.chapters) {
        return MobileChaptersPanel(
          work: work,
          onOpenChapter: openChapter,
          actions: canEdit
              ? (
                  create: createChapter,
                  createInVolume: createChapterInVolume,
                  renameVolume: renameVolume,
                  deleteVolume: deleteVolume,
                )
              : null,
        );
      }
      final document = _documentSection(section);
      return MobileWorkReferences(
        work: work,
        section: section,
        actions: canEdit
            ? MobileReferenceActions(
                databasePath: databasePath!,
                onCreate: onCreateFor(section),
                onCreateEntry: createSimpleEntry,
                onOpenGraph: openEntityGraphSection,
                onImportOutline: importOutline,
                onRegisterDocumentCreate: (create) {
                  if (document == null) {
                    return;
                  }
                  if (create == null) {
                    documentCreateHandlers.value.remove(document);
                  } else {
                    documentCreateHandlers.value[document] = create;
                  }
                },
              )
            : null,
      );
    }

    return Scaffold(
      backgroundColor: colors.canvas,
      body: SafeArea(
        bottom: false,
        child: Stack(
          children: [
            Column(
              children: [
                MobileWorkspaceHeader(
                  title: novel.title,
                  subtitle: canEdit
                      ? context.t(_sections[selectedSection.value]!)
                      : device == null
                      ? context.t(LocaleKeys.commonReadOnly)
                      : '$device · ${context.t(LocaleKeys.commonReadOnly)}',
                  onBack: () => Navigator.of(context).maybePop(),
                  actions: [
                    if (!canEdit)
                      RevericIconButton(
                        icon: RevericIcons.chat_rounded,
                        tooltip: context.t(LocaleKeys.mobileEditorAiAssistant),
                        onPressed: () => _chat(context, selectedSection.value),
                      ),
                    if (canEdit && createLabel != null && onCreate != null)
                      RevericIconButton(
                        icon: RevericIcons.add,
                        tooltip: createLabel,
                        onPressed: onCreate,
                      ),
                  ],
                ),
                MobileSectionChips(
                  labels: [for (final key in _sections.values) context.t(key)],
                  selectedIndex: _sectionOrder.indexOf(selectedSection.value),
                  onSelect: (index) => selectSection(_sectionOrder[index]),
                ),
                // 快速开书草稿：头部下方提示条，「加入书架」后作品才进书库。
                if (canEdit && novel.draft)
                  _AddToLibraryBanner(
                    onAdd: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      try {
                        await ref
                            .read(novelCommandsProvider(work.source))
                            .clearNovelDraft(work);
                      } on NovelTitleConflictException catch (error) {
                        if (!context.mounted) {
                          return;
                        }
                        messenger.showSnackBar(
                          SnackBar(
                            content: Text(
                              context.t(
                                LocaleKeys.libraryDuplicateName,
                                namedArgs: {'name': error.title},
                              ),
                            ),
                          ),
                        );
                        return;
                      }
                      if (!context.mounted) {
                        return;
                      }
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text(
                            context.t(LocaleKeys.libraryAddedToLibrary),
                          ),
                        ),
                      );
                    },
                  ),
                Expanded(
                  child: PageView.builder(
                    controller: pageController,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: _sectionOrder.length,
                    itemBuilder: (context, index) =>
                        sectionBodyFor(_sectionOrder[index]),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 快速开书草稿的提示条（编辑器头部下方）：说明尚未加入书架并提供「加入书架」按钮。
class _AddToLibraryBanner extends StatelessWidget {
  const _AddToLibraryBanner({required this.onAdd});

  final Future<void> Function() onAdd;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    return Container(
      margin: const EdgeInsets.fromLTRB(
        RevericSpacing.x3l,
        0,
        RevericSpacing.x3l,
        RevericSpacing.sm,
      ),
      padding: const EdgeInsets.only(
        left: RevericSpacing.lg,
        right: RevericSpacing.sm,
        top: RevericSpacing.sm,
        bottom: RevericSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colors.selected,
        borderRadius: BorderRadius.circular(RevericRadius.large),
      ),
      child: Row(
        children: [
          RevericIcon(
            RevericIcons.auto_awesome,
            size: 18,
            color: colors.accent,
          ),
          const SizedBox(width: RevericSpacing.md),
          Expanded(
            child: Text(
              context.t(LocaleKeys.libraryDraftShelfHint),
              style: typo.uiSmall.copyWith(color: colors.textSecondary),
            ),
          ),
          const SizedBox(width: RevericSpacing.sm),
          Material(
            color: colors.accent,
            borderRadius: BorderRadius.circular(RevericRadius.pill),
            child: InkWell(
              onTap: onAdd,
              borderRadius: BorderRadius.circular(RevericRadius.pill),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: RevericSpacing.lg,
                  vertical: RevericSpacing.xs,
                ),
                child: Text(
                  context.t(LocaleKeys.libraryAddToLibrary),
                  style: typo.uiSmallSemibold.copyWith(color: colors.onAccent),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
