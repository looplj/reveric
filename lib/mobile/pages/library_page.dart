// 职责: 移动端小说、剧本和画布作品页 — 在同一书架布局中浏览、创建和打开当前类型的作品。
// 关联文件:
//   lib/shared/widgets/confirm_dialog.dart
//   lib/mobile/features/library/filters.dart
//   lib/mobile/features/library/shelf_options_sheet.dart
//   lib/mobile/features/library/resume.dart
//   lib/mobile/features/screenplay/library_meta.dart
//   lib/mobile/widgets/novel_cover.dart
//   lib/mobile/pages/novel_create_page.dart
//   lib/shared/widgets/home/home_activity.dart
//   lib/mobile/pages/library_drafts_page.dart
//   lib/mobile/pages/novel_import_page.dart
//   lib/mobile/features/reading/reading_page.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/mobile.json
//   assets/translations/zh-CN/mobile.json
//   assets/translations/en/library.json
//   assets/translations/zh-CN/library.json
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/reading.json
//   assets/translations/zh-CN/reading.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
import 'package:easy_localization/easy_localization.dart';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../shared/components/reveric_button.dart';
import '../../shared/components/reveric_icon_button.dart';
import '../../shared/components/reveric_placeholder.dart';
import '../../shared/localization/app_localization.dart';
import '../../shared/localization/locale_keys.dart';
import '../../shared/services/screenplay_import.dart';
import '../../shared/widgets/screenplay/import_dialog.dart';
import '../../shared/models/content_status.dart';
import '../../shared/models/content_kind.dart';
import '../../shared/widgets/home/home_activity.dart';
import '../features/library/empty_work_sheet.dart';
import '../features/library/filters.dart';
import '../features/library/resume.dart';
import '../features/library/shelf_options_sheet.dart';
import '../features/screenplay/editor_page.dart';
import '../features/screenplay/library_meta.dart';
import '../../shared/models/novel.dart';
import '../../shared/models/work_ref.dart';
import '../../shared/providers/async_read.dart';
import '../../shared/providers/novel_collection_providers.dart';
import '../../shared/providers/novel_providers.dart';
import '../../shared/providers/remote_access_providers.dart';
import '../../shared/services/remote_access/client.dart';
import '../features/remote_access/device_sheet.dart';
import '../features/remote_access/link_states.dart';
import '../../shared/providers/work_resume.dart';
import '../../shared/providers/workspace_capabilities.dart';
import '../../shared/providers/settings_providers.dart';
import '../../shared/widgets/novel/screenplay_kind_mark.dart';
import '../../shared/services/novel_import.dart';
import '../../shared/theme/theme.dart';
import '../services/document_import_orchestrator.dart'
    show mobileTextDocumentImportTypeGroup;
import '../../shared/widgets/confirm_dialog.dart';
import '../widgets/novel_export_sheet.dart';
import '../features/reading/reading_page.dart';
import '../widgets/novel_cover.dart';
import 'novel_import_page.dart';
import 'novel_create_page.dart';
import 'chapter_editor_page.dart';
import 'workspace_editor_page.dart';
import 'library_drafts_page.dart';
import '../widgets/sheet.dart';
import '../../shared/widgets/collections/location.dart';
import '../../shared/widgets/collections/cover.dart';
import '../../shared/widgets/collections/empty.dart';
import '../../shared/widgets/collections/work_menu.dart';
import '../../shared/components/reveric_search_field.dart';
import '../../shared/logger/app_logger.dart';

final _log = AppLogger.forModule('Library');
const _canvasCoverAspectRatio = 16 / 10;

void _openCreate(BuildContext context, String contentKind) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => MobileNovelCreatePage(contentKind: contentKind),
    ),
  );
}

void _openEditor(BuildContext context, Novel novel, SourceRef source) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => MobileWorkspaceEditorPage(novel: novel, source: source),
    ),
  );
}

void _openReader(BuildContext context, Novel novel, SourceRef source) {
  if (source == localSource && !novel.hasContentDatabase) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(context.t(LocaleKeys.readingNoChaptersDescription)),
      ),
    );
    return;
  }
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => MobileReadingPage(
        novelId: novel.id,
        novelTitle: novel.title,
        source: source,
      ),
    ),
  );
}

class MobileLibraryPage extends HookConsumerWidget {
  const MobileLibraryPage({
    super.key,
    required this.contentKind,
    this.source = localSource,
    this.collectionId,
    this.embedded = false,
  });

  /// 当前 Tab 呈现的作品类型。
  final String contentKind;
  final SourceRef source;

  /// 旧的集合路由落到书架并选中该集合。
  final String? collectionId;

  /// 嵌在 [MobileWorksPage] 子 Tab 中时外层已处理顶部安全区。
  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final access = ref.watch(shelfCapabilitiesProvider(source));
    final peer = ref.watch(
      remoteAccessProvider.select((s) => s.peers[source.sourceId]),
    );
    final link = ref.watch(
      remoteAccessProvider.select((s) => s.links[source.sourceId]),
    );
    final reconnecting = link == RemoteLink.connecting;
    final AsyncValue<List<Novel>> shelf;
    if (source == localSource) {
      shelf = ref.watch(novelsProvider(source));
    } else {
      // 远程复用「全部」集合的订阅，加载和断线提示由下方的集合区和连接状态负责。
      final works = access.canOpen && (access.online || reconnecting)
          ? ref.watch(
              collectionWorksProvider(source, 'collection:all', contentKind),
            )
          : null;
      shelf = AsyncData(works?.value ?? const []);
    }
    bool mayImport() {
      final current = ref.read(shelfCapabilitiesProvider(source));
      return current.canImport && current.online;
    }

    final searchController = useTextEditingController();
    final searchValue = useValueListenable(searchController);
    final rawQuery = searchValue.text;
    final debounced = useDebounced(rawQuery, const Duration(milliseconds: 250));
    final effectiveQuery = rawQuery.trim().isEmpty
        ? ''
        : (debounced ?? '').trim().toLowerCase();
    final selectedCategory = useState<String?>(null);
    final sortOrder = useState(LibrarySortOrder.updated);
    final isScreenplay = contentKind == contentKindScreenplay;
    final isCanvas = contentKind == contentKindCanvas;
    final hasActions =
        access.online &&
        (access.canEdit ||
            (access.canExport && !isCanvas) ||
            (access.canOpen && contentKind == contentKindNovel));
    final isDeleting = useState(false);
    final creating = useState(false);

    Future<void> createEmptyWork() async {
      if (creating.value) {
        return;
      }
      final container = ProviderScope.containerOf(context, listen: false);
      creating.value = true;
      WorkRef? created;
      try {
        if (isCanvas) {
          if (access.canEdit) {
            queueWorkCreate(context, contentKindCanvas);
          }
          final label = context.t(LocaleKeys.libraryDefaultCanvasTitle);
          final id = await container.withProvider(
            novelCommandsProvider(source),
            (commands) => commands.createCanvas(defaultTitle: label),
          );
          created = (source: source, workId: id);
        } else {
          created = await showMobileSheet<WorkRef>(
            context: context,
            enableDrag: false,
            builder: (_) => UncontrolledProviderScope(
              container: container,
              child: EmptyWorkSheet(source: source, contentKind: contentKind),
            ),
          );
        }
        final target = created;
        if (target == null || !context.mounted || !access.canOpen) {
          return;
        }
        final work = await container.withProvider(
          novelQueriesProvider(target.source),
          (queries) => queries.getWork(target),
        );
        if (work == null) {
          throw StateError('Created work is unavailable');
        }
        if (context.mounted) {
          _openEditor(context, work, target.source);
        }
      } catch (error, stack) {
        _log.error(
          'Create or open work failed kind=$contentKind',
          error: error,
          stackTrace: stack,
        );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                context.t(
                  created == null
                      ? LocaleKeys.libraryCreateWorkFailed
                      : LocaleKeys.libraryWorkspaceLoadFailed,
                ),
              ),
            ),
          );
        }
      } finally {
        if (context.mounted) {
          creating.value = false;
        }
      }
    }

    Future<void> deleteNovel(Novel novel) async {
      if (isDeleting.value) {
        return;
      }
      final shouldDelete = await _showDeleteConfirm(context, novel);
      if (!context.mounted || !shouldDelete) {
        return;
      }
      final actions = ref.read(novelCommandsProvider(source));
      final messenger = ScaffoldMessenger.of(context);
      isDeleting.value = true;
      try {
        await actions.deleteNovel((source: source, workId: novel.id));
        if (!context.mounted) {
          return;
        }
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              context.t(
                LocaleKeys.libraryDeleteNovelSuccess,
                namedArgs: {'title': novel.title},
              ),
            ),
          ),
        );
      } catch (_) {
        if (!context.mounted) {
          return;
        }
        messenger.showSnackBar(
          SnackBar(
            content: Text(context.t(LocaleKeys.libraryDeleteNovelFailed)),
          ),
        );
      } finally {
        isDeleting.value = false;
      }
    }

    void openEditNovel(Novel novel) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MobileNovelCreatePage(existingNovel: novel),
        ),
      );
    }

    Future<void> openImportNovel({bool distill = false}) async {
      if (!mayImport()) {
        return;
      }
      final file = await openFile(
        acceptedTypeGroups: [mobileTextDocumentImportTypeGroup],
      );
      if (!context.mounted || file == null) {
        return;
      }
      final filePath = file.path;

      final novelWriteService = ref.read(novelWriteServiceProvider);
      final queries = ref.read(novelQueriesProvider(source));
      final importService = NovelImportService(
        novelWriteService: novelWriteService,
      );
      final messenger = ScaffoldMessenger.of(context);
      final NovelImportResult? importResult;
      try {
        final parsed = await importService.parseTxtFile(filePath);
        if (!context.mounted || !mayImport()) {
          return;
        }
        if (parsed.chapters.isEmpty) {
          // 提示里带了章节标题的格式要求，多留些时间读完。
          messenger.showSnackBar(
            SnackBar(
              content: Text(context.t(LocaleKeys.libraryImportTxtEmpty)),
              duration: const Duration(seconds: 8),
            ),
          );
          return;
        }
        importResult = distill
            ? await importService.importParsed(parsed)
            : await Navigator.of(context).push<NovelImportResult>(
                MaterialPageRoute(
                  builder: (_) => MobileNovelImportPage(
                    filePath: filePath,
                    parsed: parsed,
                    onSubmit:
                        ({
                          required title,
                          required description,
                          required category,
                          required type,
                          required tags,
                        }) {
                          if (!context.mounted || !mayImport()) {
                            throw StateError('workspace.read_only');
                          }
                          return importService.importParsed(
                            parsed,
                            title: title,
                            description: description,
                            category: category,
                            type: type,
                            tags: tags,
                          );
                        },
                  ),
                ),
              );
      } catch (error, stackTrace) {
        _log.error('Import novel failed', error: error, stackTrace: stackTrace);
        if (context.mounted) {
          messenger.showSnackBar(
            SnackBar(
              content: Text(context.t(LocaleKeys.libraryImportTxtFailed)),
            ),
          );
        }
        return;
      }
      if (!context.mounted || importResult == null) {
        return;
      }
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            context.t(
              LocaleKeys.libraryImportTxtSuccess,
              namedArgs: {
                'chapters': '${importResult.chapterCount}',
                'volumes': '${importResult.volumeCount}',
              },
            ),
          ),
        ),
      );

      final novel = await queries.getWork((
        source: source,
        workId: importResult.novelId,
      ));
      if (!context.mounted || novel == null) {
        return;
      }

      final kickoffTitle = distill
          ? context.t(LocaleKeys.libraryDistill)
          : null;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => MobileWorkspaceEditorPage(
            novel: novel,
            openChatOnEntry: true,
            initialChatKickoffPrompt: distill
                ? novelDistillationKickoffPrompt
                : null,
            initialChatKickoffTitle: kickoffTitle,
          ),
        ),
      );
    }

    // 导入剧本：以文件名建剧本并把原文存为资料，进编辑器后由 AI 按提示词分段读取改编。
    Future<void> importScreenplay() async {
      if (!mayImport()) {
        return;
      }
      final request = await showScreenplayImport(context, mobile: true);
      if (!context.mounted || request == null || !mayImport()) {
        return;
      }
      final novelWriteService = ref.read(novelWriteServiceProvider);
      final queries = ref.read(novelQueriesProvider(source));
      final messenger = ScaffoldMessenger.of(context);
      final navigator = Navigator.of(context);
      final kickoffTitle = context.t(LocaleKeys.libraryImportScreenplay);
      final untitled = context.t(LocaleKeys.libraryUntitledNovel);
      try {
        final title = request.source.title.isEmpty
            ? untitled
            : request.source.title;
        final id = await novelWriteService.createImportedScreenplay(
          title: title,
          sourceContent: request.source.content,
        );
        final created = await queries.getWork((source: source, workId: id));
        if (!context.mounted) {
          return;
        }
        if (created == null) {
          messenger.showSnackBar(
            SnackBar(
              content: Text(context.t(LocaleKeys.libraryCreateNovelFailed)),
            ),
          );
          return;
        }
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => MobileWorkspaceEditorPage(
              novel: created,
              initialChatKickoffPrompt: buildScreenplayImportKickoffPrompt(
                prompt: request.prompt,
                materialTitle: title,
                lineCount: request.source.lineCount,
              ),
              initialChatKickoffTitle: kickoffTitle,
            ),
          ),
        );
      } catch (error, stackTrace) {
        _log.error(
          'importScreenplay failed',
          error: error,
          stackTrace: stackTrace,
        );
        if (!context.mounted) {
          return;
        }
        messenger.showSnackBar(
          SnackBar(
            content: Text(context.t(LocaleKeys.libraryCreateNovelFailed)),
          ),
        );
      }
    }

    Future<void> updateStatus(Novel novel, String status) async {
      final actions = ref.read(novelCommandsProvider(source));
      final messenger = ScaffoldMessenger.of(context);
      try {
        await actions.updateNovelStatus(
          work: (source: source, workId: novel.id),
          status: status,
        );
        if (!context.mounted) {
          return;
        }
        messenger.showSnackBar(
          SnackBar(content: Text(context.t(LocaleKeys.commonSaved))),
        );
      } catch (_) {
        if (!context.mounted) {
          return;
        }
        messenger.showSnackBar(
          SnackBar(content: Text(context.t(LocaleKeys.homeUpdateStatusFailed))),
        );
      }
    }

    void showActions(BuildContext actionContext, Novel novel) {
      _showNovelActionsSheet(
        context: actionContext,
        novel: novel,
        source: source,
        access: access,
        onRead: () {
          if (!context.mounted) {
            return;
          }
          final current = ref.read(shelfCapabilitiesProvider(source));
          if (current.online && current.canOpen) {
            _openReader(context, novel, source);
          }
        },
        onEdit: () => openEditNovel(novel),
        onAdapt: () => openNovelAdaptation(context, novel),
        onUpdateStatus: (status) => updateStatus(novel, status),
        onDelete: () => deleteNovel(novel),
      );
    }

    // 小说有落点时直接进入对应来源的章节。只有本机需要内容库路径。
    void continueWriting(Novel work, String? chapterId) {
      if (source != localSource && work.contentKind == contentKindScreenplay) {
        final target = (source: source, workId: work.id);
        final resume = ref.read(screenplayResumeProvider(target)).value;
        if (resume != null) {
          openRemoteScreenplay(
            context,
            target,
            episodeId: resume.episodeId,
            sceneId: resume.scene?.id,
          );
          return;
        }
      }
      if (chapterId == null ||
          (source == localSource && !work.hasContentDatabase)) {
        _openEditor(context, work, source);
        return;
      }
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MobileChapterEditorPage(
            novel: work,
            source: source,
            initialChapterId: chapterId,
          ),
        ),
      );
    }

    // 小说库支持新建/导入/蒸馏；剧本库导入走 AI 改编。
    void showCreateSheet() => _showCreateSheet(
      context: context,
      createLabelKey: isScreenplay
          ? LocaleKeys.libraryCreateScreenplay
          : LocaleKeys.libraryCreateNovel,
      onCreate: access.canCreate
          ? () => _openCreate(context, contentKind)
          : null,
      onDistill: isScreenplay || !access.canImport
          ? null
          : () => openImportNovel(distill: true),
      importLabelKey: isScreenplay
          ? LocaleKeys.libraryImportScreenplay
          : LocaleKeys.libraryImportTxt,
      onImport: !access.canImport
          ? null
          : isScreenplay
          ? importScreenplay
          : openImportNovel,
    );

    return Scaffold(
      backgroundColor: colors.canvas,
      body: SafeArea(
        top: !embedded,
        bottom: false,
        child: shelf.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => Center(
            child: Text(context.t(LocaleKeys.libraryDatabaseLoadFailed)),
          ),
          data: (everything) {
            final allNovels = everything
                .where((n) => n.contentKind == contentKind)
                .toList();
            // 搜索时收起继续写和最近，结果直接顶到搜索框下面。
            final recent = allNovels.shelfVisible.sortedForShelf(
              LibrarySortOrder.updated,
            );
            final showTop =
                access.canOpen && rawQuery.trim().isEmpty && recent.isNotEmpty;
            return Column(
              children: [
                _Header(
                  device: embedded ? const MobileDevicePill() : null,
                  hasDrafts: access.canEdit && allNovels.drafts.isNotEmpty,
                  online: access.online,
                  showCreate:
                      access.canCreate || (!isCanvas && access.canImport),
                  onOpenDrafts: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            MobileLibraryDraftsPage(contentKind: contentKind),
                      ),
                    );
                  },
                  createLabel: context.t(
                    isCanvas
                        ? LocaleKeys.libraryCreateCanvas
                        : LocaleKeys.commonCreate,
                  ),
                  onCreate: !access.online || creating.value
                      ? null
                      : isCanvas || (access.canCreate && !access.canEdit)
                      ? createEmptyWork
                      : showCreateSheet,
                ),
                if (reconnecting) const MobileRemoteStrip(),
                if (peer != null &&
                    link != null &&
                    link != RemoteLink.online &&
                    !reconnecting)
                  Expanded(
                    child: MobileRemoteOffline(peer: peer, link: link),
                  )
                else
                  Expanded(
                    child: IgnorePointer(
                      ignoring: reconnecting,
                      child: Opacity(
                        opacity: reconnecting ? .5 : 1,
                        child: LibraryCollectionRegion(
                          source: source,
                          key: ValueKey(source),
                          contentKind: contentKind,
                          mobile: true,
                          initialCollectionId: collectionId,
                          // 切集合清掉分类筛选，搜索和排序沿用。
                          onChange: () => selectedCategory.value = null,
                          builder: (context, location) {
                            // 首批作品就绪后再挂载滚动区，避免空列表把已保存的位置夹到 0。
                            if (!location.works.hasValue &&
                                !location.works.hasError) {
                              return const Center(
                                child: CircularProgressIndicator(),
                              );
                            }
                            final novels = location.works.value ?? <Novel>[];
                            final category = selectedCategory.value;
                            final filtered = novels
                                .whereCategory(category)
                                .where(
                                  (n) =>
                                      effectiveQuery.isEmpty ||
                                      n.title.toLowerCase().contains(
                                        effectiveQuery,
                                      ),
                                )
                                .toList()
                                .sortedForShelf(sortOrder.value);

                            // 小说和剧本沿用竖版封面，画布沿用桌面的横版比例。
                            const horizontalPadding = RevericSpacing.x3l * 2;
                            const crossAxisSpacing = RevericSpacing.x2l;
                            const infoZone =
                                78.0; // 标题 + 字数 + 状态 chip + 间距 预留高度
                            const columnCount = 2;
                            final cellWidth =
                                (MediaQuery.sizeOf(context).width -
                                    horizontalPadding -
                                    crossAxisSpacing * (columnCount - 1)) /
                                columnCount;
                            final coverAspectRatio = isCanvas
                                ? _canvasCoverAspectRatio
                                : 3 / 4;
                            final gridItemExtent =
                                cellWidth / coverAspectRatio + infoZone;

                            return CurrentCollectionScope(
                              collection: location.current,
                              child: CustomScrollView(
                                key: PageStorageKey((source, contentKind)),
                                primary: false,
                                slivers: [
                                  // 收起顶部时靠 key 对齐，搜索框不会被重建而丢焦点。
                                  if (showTop)
                                    SliverToBoxAdapter(
                                      key: const ValueKey('library-top'),
                                      child: AbsorbPointer(
                                        absorbing: !access.online,
                                        child: _LibraryTop(
                                          source: source,
                                          recent: recent,
                                          onContinue: continueWriting,
                                        ),
                                      ),
                                    ),
                                  if (showTop)
                                    SliverToBoxAdapter(
                                      child: _SectionLabel(
                                        text: context.t(
                                          LocaleKeys.homeNavWorks,
                                        ),
                                      ),
                                    ),
                                  SliverToBoxAdapter(
                                    key: const ValueKey('library-filters'),
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        RevericSpacing.x3l,
                                        RevericSpacing.xs,
                                        RevericSpacing.x3l,
                                        RevericSpacing.xs,
                                      ),
                                      child: RevericSearchField(
                                        controller: searchController,
                                        hint: context.t(
                                          LocaleKeys.librarySearchPlaceholder,
                                        ),
                                        // 触摸目标保持原高度，组件默认的 36 在手机上偏小。
                                        height: RevericSizes.buttonHeight,
                                        radius: RevericRadius.pill,
                                        fillColor: colors.surface,
                                        highlightWhenFilled: true,
                                      ),
                                    ),
                                  ),
                                  SliverPersistentHeader(
                                    pinned: true,
                                    delegate: MobileCollectionRowDelegate(
                                      location: location,
                                      filterActive:
                                          category != null ||
                                          sortOrder.value !=
                                              LibrarySortOrder.updated,
                                      onOpenFilter: () =>
                                          showMobileShelfOptionsSheet(
                                            context,
                                            novels: novels,
                                            contentKind: contentKind,
                                            sortOrder: sortOrder.value,
                                            onSortChanged: (value) =>
                                                sortOrder.value = value,
                                            category: category,
                                            onCategoryChanged: (value) =>
                                                selectedCategory.value = value,
                                          ),
                                    ),
                                  ),
                                  if (location.works.hasError ||
                                      location.current?.builtin != true &&
                                          novels.isEmpty)
                                    SliverFillRemaining(
                                      hasScrollBody: false,
                                      child: CollectionEmpty(
                                        location: location,
                                      ),
                                    )
                                  else if (filtered.isEmpty &&
                                      novels.isNotEmpty)
                                    // 书架有作品只是被筛空了，别显示「还没有作品」误导用户。
                                    SliverFillRemaining(
                                      hasScrollBody: false,
                                      child: _NoMatchState(
                                        onClear: () {
                                          searchController.clear();
                                          selectedCategory.value = null;
                                        },
                                      ),
                                    )
                                  else if (filtered.isEmpty)
                                    SliverFillRemaining(
                                      hasScrollBody: false,
                                      child: switch (contentKind) {
                                        contentKindCanvas => Center(
                                          child: RevericPlaceholder.empty(
                                            icon: RevericIcons.flow_arrow,
                                            title: context.t(
                                              LocaleKeys.libraryCreateCanvas,
                                            ),
                                            description: context.t(
                                              LocaleKeys
                                                  .homeCreateCanvasCardSubtitle,
                                            ),
                                            action: !access.canCreate
                                                ? null
                                                : RevericButton.primary(
                                                    label: context.t(
                                                      LocaleKeys
                                                          .libraryCreateCanvas,
                                                    ),
                                                    onPressed:
                                                        !access.online ||
                                                            creating.value
                                                        ? null
                                                        : createEmptyWork,
                                                  ),
                                          ),
                                        ),
                                        contentKindScreenplay => Center(
                                          child: Text(
                                            context.t(
                                              LocaleKeys.libraryNoScreenplays,
                                            ),
                                          ),
                                        ),
                                        _ => _EmptyState(),
                                      },
                                    )
                                  else
                                    SliverPadding(
                                      padding: const EdgeInsets.fromLTRB(
                                        RevericSpacing.x3l,
                                        RevericSpacing.x2l,
                                        RevericSpacing.x3l,
                                        RevericSpacing.x4l,
                                      ),
                                      sliver: SliverGrid(
                                        gridDelegate:
                                            SliverGridDelegateWithFixedCrossAxisCount(
                                              crossAxisCount: columnCount,
                                              mainAxisSpacing:
                                                  RevericSpacing.x2l,
                                              crossAxisSpacing:
                                                  crossAxisSpacing,
                                              mainAxisExtent: gridItemExtent,
                                            ),
                                        delegate: SliverChildBuilderDelegate(
                                          (context, index) => _NovelGridItem(
                                            novel: filtered[index],
                                            source: source,
                                            onTap:
                                                access.canOpen && access.online
                                                ? () => _openEditor(
                                                    context,
                                                    filtered[index],
                                                    source,
                                                  )
                                                : null,
                                            onLongPress: hasActions
                                                ? () => showActions(
                                                    context,
                                                    filtered[index],
                                                  )
                                                : null,
                                          ),
                                          childCount: filtered.length,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 作品页顶部：继续写一部，再横滑列出另外几部最近的。
class _LibraryTop extends StatelessWidget {
  const _LibraryTop({
    required this.source,
    required this.recent,
    required this.onContinue,
  });

  final SourceRef source;

  /// 书架可见的作品，按最近编辑排好。
  final List<Novel> recent;
  final void Function(Novel work, String? chapterId) onContinue;

  @override
  Widget build(BuildContext context) {
    final others = recent.skip(1).take(5).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            RevericSpacing.x3l,
            RevericSpacing.xs,
            RevericSpacing.x3l,
            RevericSpacing.x3l,
          ),
          child: MobileResumeCard(
            source: source,
            work: recent.first,
            onContinue: (chapterId) => onContinue(recent.first, chapterId),
          ),
        ),
        // 作品太少时横滑只剩一两张，单独成栏显得空，直接收起。
        if (recent.length >= 3) ...[
          _SectionLabel(text: context.t(LocaleKeys.homeResumeRecent)),
          MobileRecentStrip(
            source: source,
            works: others,
            onOpen: (work) => _openEditor(context, work, source),
          ),
          const SizedBox(height: RevericSpacing.x3l),
        ],
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        RevericSpacing.x3l,
        0,
        RevericSpacing.x3l,
        RevericSpacing.md,
      ),
      child: Text(
        text,
        style: typo.uiSmallSemibold.copyWith(color: colors.textMuted),
      ),
    );
  }
}

void _showCreateSheet({
  required BuildContext context,
  required String createLabelKey,
  required VoidCallback? onCreate,
  required VoidCallback? onDistill,
  required String importLabelKey,
  required VoidCallback? onImport,
}) {
  final colors = RevericTheme.colorsOf(context);
  showMobileSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      Widget item(String icon, String labelKey, VoidCallback action) =>
          _SheetItem(
            icon: icon,
            iconColor: colors.textSecondary,
            label: sheetContext.t(labelKey),
            onTap: () {
              Navigator.of(sheetContext).pop();
              action();
            },
          );
      return Padding(
        padding: const EdgeInsets.only(bottom: RevericSpacing.x5l),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (onCreate != null)
              item(RevericIcons.add, createLabelKey, onCreate),
            if (onImport != null)
              item(RevericIcons.upload, importLabelKey, onImport),
            if (onDistill != null)
              item(
                RevericIcons.auto_awesome,
                LocaleKeys.libraryDistill,
                onDistill,
              ),
          ],
        ),
      );
    },
  );
}

String _greetingShortKey(int hour) {
  if (hour >= 5 && hour < 12) return LocaleKeys.homeGreetingMorningShort;
  if (hour >= 12 && hour < 18) return LocaleKeys.homeGreetingAfternoonShort;
  if (hour >= 18 && hour < 23) return LocaleKeys.homeGreetingEveningShort;
  return LocaleKeys.homeGreetingNightShort;
}

String _dateLabel(BuildContext context, DateTime now) {
  if (context.locale.languageCode.toLowerCase().startsWith('zh')) {
    return '${now.month}月${now.day}日';
  }
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${months[now.month - 1]} ${now.day}';
}

class _Header extends ConsumerWidget {
  const _Header({
    required this.device,
    required this.hasDrafts,
    required this.showCreate,
    required this.online,
    required this.onOpenDrafts,
    required this.createLabel,
    required this.onCreate,
  });

  /// 作品 Tab 内显示设备切换按钮，其余入口为空。
  final Widget? device;
  final bool hasDrafts, showCreate, online;
  final VoidCallback onOpenDrafts;
  final String createLabel;
  final VoidCallback? onCreate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final now = DateTime.now();
    final username = ref.watch(
      appSettingsProvider.select((s) => s.asData?.value.username.trim() ?? ''),
    );
    final greeting = context.t(_greetingShortKey(now.hour));

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        RevericSpacing.x3l,
        RevericSpacing.md,
        RevericSpacing.x3l,
        RevericSpacing.lg,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  spacing: RevericSpacing.sm,
                  children: [
                    if (device case final device?) Flexible(child: device),
                    Text(
                      _dateLabel(context, now),
                      style: typo.uiTinySemibold.copyWith(
                        color: colors.textSubtle,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: RevericSpacing.xxs),
                Text(
                  username.isEmpty
                      ? greeting
                      : context.t(
                          LocaleKeys.homeGreetingPersonalizedSimple,
                          namedArgs: {'greeting': greeting, 'name': username},
                        ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typo.heading2.copyWith(color: colors.textPrimary),
                ),
              ],
            ),
          ),
          if (hasDrafts)
            RevericIconButton(
              icon: RevericIcons.inbox_outlined,
              tooltip: context.t(LocaleKeys.libraryDrafts),
              onPressed: online ? onOpenDrafts : null,
            ),
          const SizedBox(width: RevericSpacing.xs),
          if (showCreate)
            IconButton.filled(
              tooltip: createLabel,
              style: IconButton.styleFrom(
                backgroundColor: colors.accent,
                foregroundColor: colors.onAccent,
              ),
              onPressed: onCreate,
              icon: RevericIcon(
                RevericIcons.add,
                size: 22,
                color: colors.onAccent,
              ),
            ),
        ],
      ),
    );
  }
}

class _NovelGridItem extends StatelessWidget {
  const _NovelGridItem({
    required this.novel,
    required this.source,
    required this.onTap,
    required this.onLongPress,
  });

  final Novel novel;
  final SourceRef source;
  final VoidCallback? onTap, onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final isCanvas = novel.contentKind == contentKindCanvas;

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(RevericRadius.large),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // width 撑满，避免无封面降级时 Stack 收缩成文字宽度的窄条。
          if (isCanvas)
            AspectRatio(
              aspectRatio: _canvasCoverAspectRatio,
              child: CollectionWorkCover(work: novel, source: source),
            )
          else
            Expanded(
              child: SizedBox(
                width: double.infinity,
                child: MobileNovelCover(
                  novel: novel,
                  source: source,
                  fontSize: 16,
                ),
              ),
            ),
          const SizedBox(height: RevericSpacing.sm),
          Text(
            novel.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: typo.uiSemibold.copyWith(color: colors.textPrimary),
          ),
          const SizedBox(height: RevericSpacing.xxs),
          // 小说记字数，剧本记季 / 集 / 场；混排时剧本前多一个标记。
          if (novel.contentKind == contentKindScreenplay)
            Row(
              children: [
                const Flexible(child: ScreenplayKindMark()),
                const SizedBox(width: RevericSpacing.xs),
                Expanded(
                  child: MobileScreenplayMetaLabel(
                    novel: novel,
                    source: source,
                  ),
                ),
              ],
            )
          else if (!isCanvas)
            Text(
              formatHomeWordCountLabel(context, novel.wordCount),
              style: typo.uiTiny.copyWith(color: colors.textMuted),
            ),
          const SizedBox(height: RevericSpacing.xxs),
          _StatusChip(status: novel.status),
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final (color, key) = switch (status) {
      contentStatusFinished => (
        colors.success,
        LocaleKeys.libraryStatusFinished,
      ),
      contentStatusAbandoned => (
        colors.textMuted,
        LocaleKeys.libraryStatusAbandoned,
      ),
      contentStatusArchived => (
        colors.accentAmber,
        LocaleKeys.libraryStatusArchived,
      ),
      _ => (colors.accentWarm, LocaleKeys.libraryStatusInProgress),
    };
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.sm,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(RevericRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
          ),
          const SizedBox(width: RevericSpacing.xxs),
          Flexible(
            child: Text(
              context.t(key),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: typo.uiTinySemibold.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(RevericSpacing.x6l),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RevericIcon(
              RevericIcons.menu_book_rounded,
              size: 40,
              color: colors.textSubtle,
            ),
            const SizedBox(height: RevericSpacing.lg),
            Text(
              context.t(LocaleKeys.libraryNoNovels),
              style: typo.uiSemibold.copyWith(color: colors.textSecondary),
            ),
            const SizedBox(height: RevericSpacing.xs),
            Text(
              context.t(LocaleKeys.libraryNoNovelsHint),
              textAlign: TextAlign.center,
              style: typo.uiSmall.copyWith(color: colors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _NoMatchState extends StatelessWidget {
  const _NoMatchState({required this.onClear});

  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(RevericSpacing.x6l),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RevericIcon(
              RevericIcons.search,
              size: 40,
              color: colors.textSubtle,
            ),
            const SizedBox(height: RevericSpacing.lg),
            Text(
              context.t(LocaleKeys.libraryNoMatchingWorks),
              style: typo.uiSemibold.copyWith(color: colors.textSecondary),
            ),
            const SizedBox(height: RevericSpacing.md),
            RevericButton.secondary(
              label: context.t(LocaleKeys.libraryClearFilters),
              onPressed: onClear,
            ),
          ],
        ),
      ),
    );
  }
}

/// 长按作品弹出底部操作面板，对齐桌面端 context menu 的操作集。
void _showNovelActionsSheet({
  required BuildContext context,
  required Novel novel,
  required SourceRef source,
  required WorkspaceCapabilities access,
  required VoidCallback onRead,
  required VoidCallback onEdit,
  required VoidCallback onAdapt,
  required ValueSetter<String> onUpdateStatus,
  required VoidCallback onDelete,
}) {
  final colors = RevericTheme.colorsOf(context);
  final typo = RevericTheme.typographyOf(context);

  final isCanvas = novel.contentKind == contentKindCanvas;
  final isFinished = novel.status == contentStatusFinished;
  final isAbandoned = novel.status == contentStatusAbandoned;
  final isArchived = novel.status == contentStatusArchived;
  final isActive = !isFinished && !isAbandoned && !isArchived;

  showMobileSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.x3l),
            child: Text(
              novel.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: typo.uiSemibold.copyWith(color: colors.textPrimary),
            ),
          ),
          const SizedBox(height: RevericSpacing.sm),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: RevericSpacing.x5l),
              children: [
                if (access.canEdit) ...[
                  _SheetItem(
                    icon: RevericIcons.edit_outlined,
                    iconColor: colors.textSecondary,
                    label: sheetContext.t(LocaleKeys.commonEdit),
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      onEdit();
                    },
                  ),
                ],
                if (access.canOpen && novel.contentKind == contentKindNovel)
                  _SheetItem(
                    icon: RevericIcons.menu_book_outlined,
                    iconColor: colors.textSecondary,
                    label: sheetContext.t(LocaleKeys.libraryActionRead),
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      onRead();
                    },
                  ),
                // 改编只从书架上的小说出发 —— 草稿不在来源小说下拉里，选不回来。
                if (access.canEdit &&
                    novel.contentKind == contentKindNovel &&
                    !novel.draft)
                  _SheetItem(
                    icon: RevericIcons.movie_outlined,
                    iconColor: colors.textSecondary,
                    label: sheetContext.t(LocaleKeys.libraryActionAdapt),
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      onAdapt();
                    },
                  ),
                if (access.canExport && !isCanvas)
                  _SheetItem(
                    icon: RevericIcons.download,
                    iconColor: colors.textSecondary,
                    label: sheetContext.t(LocaleKeys.libraryExportNovel),
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      showNovelExportSheet(context, novel, source: source);
                    },
                  ),
                if (access.canEdit) ...[
                  ...collectionWorkMenuItems(context, novel, mobile: true).map(
                    (item) => _SheetItem(
                      icon: item.icon!,
                      iconColor: colors.textSecondary,
                      label: item.label,
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        item.onTap!();
                      },
                    ),
                  ),
                  Divider(height: 1, color: colors.borderSubtle),
                  if (isActive) ...[
                    if (!isCanvas)
                      _SheetItem(
                        icon: RevericIcons.check_circle_outline,
                        iconColor: colors.accent,
                        label: sheetContext.t(LocaleKeys.libraryActionFinish),
                        onTap: () {
                          Navigator.of(sheetContext).pop();
                          onUpdateStatus(contentStatusFinished);
                        },
                      ),
                    _SheetItem(
                      icon: RevericIcons.archive_outlined,
                      iconColor: colors.accentAmber,
                      label: sheetContext.t(LocaleKeys.libraryActionArchive),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        onUpdateStatus(contentStatusArchived);
                      },
                    ),
                    _SheetItem(
                      icon: RevericIcons.block_outlined,
                      iconColor: colors.textMuted,
                      label: sheetContext.t(LocaleKeys.libraryActionAbandon),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        onUpdateStatus(contentStatusAbandoned);
                      },
                    ),
                  ] else
                    _SheetItem(
                      icon: RevericIcons.play_circle_outline,
                      iconColor: colors.accent,
                      label: sheetContext.t(LocaleKeys.libraryActionResume),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        onUpdateStatus(contentStatusInProgress);
                      },
                    ),
                  Divider(height: 1, color: colors.borderSubtle),
                  _SheetItem(
                    icon: RevericIcons.delete_outline,
                    iconColor: colors.deletionBorder,
                    label: sheetContext.t(LocaleKeys.commonDelete),
                    isDestructive: true,
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      onDelete();
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
      );
    },
  );
}

class _SheetItem extends StatelessWidget {
  const _SheetItem({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.onTap,
    this.isDestructive = false,
  });

  final String icon;
  final Color iconColor;
  final String label;
  final VoidCallback onTap;
  final bool isDestructive;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return ListTile(
      leading: RevericIcon(icon, size: 20, color: iconColor),
      title: Text(
        label,
        style: typo.ui.copyWith(
          color: isDestructive ? colors.deletionBorder : colors.textPrimary,
        ),
      ),
      onTap: onTap,
    );
  }
}

Future<bool> _showDeleteConfirm(BuildContext context, Novel novel) {
  return showConfirmDialog(
    context,
    title: context.t(LocaleKeys.commonDelete),
    message: context.t(
      LocaleKeys.libraryDeleteNovelConfirm,
      namedArgs: {'title': novel.title},
    ),
    confirmLabel: context.t(LocaleKeys.commonDelete),
    variant: ConfirmDialogVariant.error,
  );
}
