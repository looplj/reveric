// 职责: 统一媒体资产库视图 — 支持全局与作品级筛选、分页浏览、预览、入库、收藏、共享与导入导出。
// 关联文件:
//   lib/desktop/features/asset/asset_library_card.dart
//   lib/desktop/features/asset/asset_detail_panel.dart
//   lib/desktop/features/asset/media_preview.dart
//   lib/shared/providers/production_media.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/assets.json
//   assets/translations/zh-CN/assets.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/library.json
//   assets/translations/zh-CN/library.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
//   .agents/rules/file-access.md
//   .agents/rules/search-debounce.md
//   .agents/rules/data-deletion.md
import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_filter_chip.dart';
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/components/reveric_placeholder.dart';
import '../../../shared/components/reveric_search_field.dart';
import '../../../shared/components/reveric_segmented_control.dart';
import '../../../shared/components/reveric_select.dart';
import '../../../shared/models/production/library_asset.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/logger/app_logger.dart';
import '../../../shared/models/optional.dart';
import '../../../shared/models/content_kind.dart';
import '../../../shared/models/novel.dart';
import '../../../shared/models/production/builtin_voices.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/providers/production_media.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/utils/export_save_location.dart';
import '../../../shared/widgets/app_background.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../widgets/desktop_window_frame.dart';
import 'asset_detail_panel.dart';
import 'asset_library_card.dart';
import 'media_preview.dart';

final _log = AppLogger.forModule('AssetLibrary');

const _globalScopeAll = '__all__';
const _globalScopeShared = '__shared__';

enum _WorkScopeMode { current, currentAndShared, shared }

enum _StatusFilter { all, inLibrary, favorites }

const _importExtensions = [
  'png',
  'jpg',
  'jpeg',
  'webp',
  'mp4',
  'mov',
  'mkv',
  'webm',
  'mp3',
  'wav',
  'm4a',
  'flac',
  'ogg',
  'aac',
];

class AssetLibraryView extends StatelessWidget {
  const AssetLibraryView({
    super.key,
    this.source = localSource,
    this.fixedNovelId,
    this.compact = false,
    this.showHeader = true,
    this.headerGestureExclusionKey,
    this.headerTrailingInset = 0,
    this.pageSize = 60,
    this.onClose,
    this.onOpenWork,
    this.onAddToCanvas,
  });

  final SourceRef source;

  /// 非空时锁定到指定作品（剧本 Rail / 画布侧抽屉）；为空时为首页全局资产库。
  final String? fixedNovelId;

  /// 紧凑模式：用于画布侧抽屉，收起右侧详情栏并使用紧凑头部与网格。
  final bool compact;

  /// 是否显示顶栏（首页和独立区域显示；嵌套在自带面包屑的区域里也可保留精简工具条）。
  final bool showHeader;
  final GlobalKey? headerGestureExclusionKey;
  final double headerTrailingInset;
  final int pageSize;
  final VoidCallback? onClose;
  final ValueChanged<String>? onOpenWork;
  final Future<void> Function(LibraryAsset asset)? onAddToCanvas;

  @override
  Widget build(BuildContext context) => HookConsumer(
    key: ValueKey((source, fixedNovelId)),
    builder: (context, ref, _) => _buildLibrary(context, ref),
  );

  Widget _buildLibrary(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final queries = ref.watch(assetQueriesProvider(source));
    final novelsAsync = ref.watch(novelsProvider(source));
    final backgroundActive = ref.watch(appBackgroundActiveProvider);

    final isGlobal = fixedNovelId == null;
    final globalScope = useState<String>(_globalScopeAll);
    final workScope = useState<_WorkScopeMode>(_WorkScopeMode.current);
    final typeFilter = useState<String?>(null);
    final statusFilter = useState(
      isGlobal ? _StatusFilter.inLibrary : _StatusFilter.all,
    );
    final search = useDebouncedSearch();
    final limit = useState<int>(pageSize);
    final selectedId = useState<String?>(null);
    final busy = useState(false);
    final importing = useState(false);

    // 筛选条件变化时回到第一页，避免深分页偏移残留。
    useEffect(
      () {
        limit.value = pageSize;
        return null;
      },
      [
        fixedNovelId,
        globalScope.value,
        workScope.value,
        typeFilter.value,
        statusFilter.value,
        search.query,
        pageSize,
      ],
    );

    final works = novelsAsync.asData?.value ?? const <Novel>[];
    final workById = useMemoized(
      () => {for (final work in works) work.id: work},
      [works],
    );

    // 全局模式下若当前选中的作品已被删除，自动回到全部。
    useEffect(() {
      if (isGlobal &&
          globalScope.value != _globalScopeAll &&
          globalScope.value != _globalScopeShared &&
          novelsAsync.hasValue &&
          !workById.containsKey(globalScope.value)) {
        globalScope.value = _globalScopeAll;
      }
      return null;
    }, [isGlobal, globalScope.value, novelsAsync.hasValue, workById]);

    final filter = useMemoized(
      () {
        final query = search.query;
        final searchMatchIds = [
          if (query.isNotEmpty)
            for (final voice in productionBuiltinVoices)
              if (context.t(voice.nameKey).toLowerCase().contains(query))
                voice.assetId,
        ];
        if (isGlobal) {
          final scope = globalScope.value;
          return AssetQueryFilter(
            novelId: scope == _globalScopeAll || scope == _globalScopeShared
                ? null
                : scope,
            sharedOnly: scope == _globalScopeShared,
            type: typeFilter.value,
            inLibraryOnly: statusFilter.value == _StatusFilter.inLibrary,
            favoriteOnly: statusFilter.value == _StatusFilter.favorites,
            searchQuery: query,
            searchMatchIds: searchMatchIds,
          );
        }
        return AssetQueryFilter(
          novelId: workScope.value == _WorkScopeMode.shared
              ? null
              : fixedNovelId,
          includeShared: workScope.value == _WorkScopeMode.currentAndShared,
          sharedOnly: workScope.value == _WorkScopeMode.shared,
          type: typeFilter.value,
          inLibraryOnly: statusFilter.value == _StatusFilter.inLibrary,
          favoriteOnly: statusFilter.value == _StatusFilter.favorites,
          searchQuery: query,
          searchMatchIds: searchMatchIds,
        );
      },
      [
        isGlobal,
        fixedNovelId,
        globalScope.value,
        workScope.value,
        typeFilter.value,
        statusFilter.value,
        search.query,
        Localizations.localeOf(context),
      ],
    );

    final assetsSnap = useStream(
      useMemoized(() => queries.watchPage(source, filter, limit: limit.value), [
        queries,
        source,
        filter,
        limit.value,
      ]),
    );
    final countSnap = useStream(
      useMemoized(() => queries.watchCount(source, filter), [
        queries,
        source,
        filter,
      ]),
    );

    // 详情栏单独订阅选中资产：在当前筛选下移出资产库或取消收藏后，
    // 卡片会从网格消失，但详情栏保持打开，便于撤销操作。
    final selectedSnap = useStream(
      useMemoized(
        () => selectedId.value == null
            ? null
            : queries.watchAsset((source: source, assetId: selectedId.value!)),
        [queries, source, selectedId.value],
      ),
      preserveState: false,
    );

    final items = assetsSnap.data ?? const <LibraryAsset>[];
    final totalCount = countSnap.data ?? items.length;
    final hasMore = items.length < totalCount;
    final selectedAsset = selectedId.value == null
        ? null
        : selectedSnap.data ??
              items.where((a) => a.id == selectedId.value).firstOrNull;
    final filtersActive =
        search.query.isNotEmpty ||
        typeFilter.value != null ||
        statusFilter.value != _StatusFilter.all;

    void showMessage(String text) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }

    String sourceLabelFor(LibraryAsset asset) {
      if (asset.isProtectedBuiltin) {
        return context.t(LocaleKeys.productionBuiltinVoices);
      }
      final nid = asset.novelId;
      if (nid == null) {
        return context.t(LocaleKeys.assetLibraryScopeShared);
      }
      final work = workById[nid];
      if (work != null) {
        return work.title;
      }
      return context.t(LocaleKeys.assetLibraryWorkDeleted);
    }

    Future<void> runBusy(Future<void> Function() task) async {
      if (busy.value) {
        return;
      }
      busy.value = true;
      try {
        await task();
      } finally {
        if (context.mounted) {
          busy.value = false;
        }
      }
    }

    Future<void> openPreview(LibraryAsset asset) async {
      final container = ProviderScope.containerOf(context, listen: false);
      await showDialog<void>(
        context: context,
        builder: (_) => UncontrolledProviderScope(
          container: container,
          child: AssetPreviewDialog(
            asset: asset.ref,
            work: fixedNovelId == null
                ? null
                : (source: source, workId: fixedNovelId!),
          ),
        ),
      );
    }

    Future<void> importMedia() async {
      final commands = ref.read(assetCommandsProvider(source));
      final targetNovelId = filter.novelId;
      final file = await openFile(
        acceptedTypeGroups: [
          XTypeGroup(
            label: context.t(LocaleKeys.assetLibraryTitle),
            extensions: _importExtensions,
          ),
        ],
      );
      if (file == null || !context.mounted) {
        return;
      }
      importing.value = true;
      await runBusy(() async {
        try {
          final imported = await commands.importMedia(
            source,
            work: targetNovelId == null
                ? null
                : (source: source, workId: targetNovelId),
            file: File(file.path),
            name: file.name,
            addToLibrary: true,
          );
          if (!context.mounted) {
            return;
          }
          selectedId.value = imported.id;
          showMessage(
            context.t(
              LocaleKeys.assetLibraryImportSuccess,
              namedArgs: {'name': imported.name},
            ),
          );
        } catch (error, stack) {
          _log.error(
            'asset library import failed',
            error: error,
            stackTrace: stack,
          );
          if (context.mounted) {
            showMessage(context.t(LocaleKeys.mediaImportFailed));
          }
        }
      });
      if (context.mounted) {
        importing.value = false;
      }
    }

    // 单字段开关是即时写入，不占用全局 busy，避免导入按钮转圈、其他操作被吞。
    Future<void> toggleLibrary(LibraryAsset asset) async {
      try {
        await ref
            .read(assetCommandsProvider(source))
            .update(
              asset.ref,
              ownerId: asset.novelId,
              inLibrary: Optional.present(!asset.inLibrary),
            );
      } catch (error, stack) {
        _log.error(
          'toggle inLibrary failed id=${asset.id}',
          error: error,
          stackTrace: stack,
        );
        if (context.mounted) {
          showMessage(context.t(LocaleKeys.commonSaveFailed));
        }
      }
    }

    // 单字段开关是即时写入，不占用全局 busy，避免导入按钮转圈、其他操作被吞。
    Future<void> toggleFavorite(LibraryAsset asset) async {
      try {
        await ref
            .read(assetCommandsProvider(source))
            .update(
              asset.ref,
              ownerId: asset.novelId,
              favorite: Optional.present(!asset.favorite),
            );
      } catch (error, stack) {
        _log.error(
          'toggle favorite failed id=${asset.id}',
          error: error,
          stackTrace: stack,
        );
        if (context.mounted) {
          showMessage(context.t(LocaleKeys.commonSaveFailed));
        }
      }
    }

    Future<void> shareGlobally(LibraryAsset asset) async {
      final sourceNovelId = asset.novelId;
      if (sourceNovelId == null) {
        return;
      }
      await runBusy(() async {
        try {
          await ref
              .read(assetCommandsProvider(source))
              .share(
                asset.ref,
                owner: (source: source, workId: sourceNovelId),
                addToLibrary: true,
              );
          if (context.mounted) {
            showMessage(context.t(LocaleKeys.assetLibraryShareGlobalDone));
          }
        } catch (error, stack) {
          _log.error(
            'share global failed id=${asset.id}',
            error: error,
            stackTrace: stack,
          );
          if (context.mounted) {
            showMessage(context.t(LocaleKeys.productionAssetShareFailed));
          }
        }
      });
    }

    Future<void> exportAsset(LibraryAsset asset) async {
      final location = await getExportSaveLocation(suggestedName: asset.name);
      if (location == null || !context.mounted) {
        return;
      }
      await runBusy(() async {
        try {
          await ref
              .read(assetCommandsProvider(source))
              .exportMedia(asset.ref, destination: location.path);
          if (context.mounted) {
            showMessage(context.t(LocaleKeys.assetLibraryExportSuccess));
          }
        } catch (error, stack) {
          _log.error(
            'export asset failed id=${asset.id}',
            error: error,
            stackTrace: stack,
          );
          if (context.mounted) {
            showMessage(context.t(LocaleKeys.mediaExportFailed));
          }
        }
      });
    }

    Future<void> deleteAsset(LibraryAsset asset) async {
      final confirmed = await showConfirmDialog(
        context,
        title: context.t(LocaleKeys.commonDelete),
        message: context.t(LocaleKeys.mediaDeleteConfirm),
        confirmLabel: context.t(LocaleKeys.commonDelete),
        variant: ConfirmDialogVariant.error,
      );
      if (!confirmed || !context.mounted) {
        return;
      }
      await runBusy(() async {
        try {
          await ref
              .read(assetCommandsProvider(source))
              .delete(asset.ref, ownerId: asset.novelId);
          if (context.mounted && selectedId.value == asset.id) {
            selectedId.value = null;
          }
          if (context.mounted) {
            showMessage(context.t(LocaleKeys.commonDeleted));
          }
        } catch (error, stack) {
          _log.error(
            'delete asset failed id=${asset.id}',
            error: error,
            stackTrace: stack,
          );
          if (context.mounted) {
            showMessage(context.t(LocaleKeys.commonDeleteFailed));
          }
        }
      });
    }

    Future<void> placeOnCanvas(LibraryAsset asset) async {
      final callback = onAddToCanvas;
      if (callback == null) {
        return;
      }
      await runBusy(() async {
        try {
          // 抽屉仅允许当前作品和共享素材。跨作品选取在选择器中显式确认。
          if (fixedNovelId != null &&
              !asset.visibleIn((source: source, workId: fixedNovelId!))) {
            throw StateError('asset.work_mismatch');
          }
          await callback(asset);
        } catch (error, stack) {
          _log.error(
            'add asset to canvas failed id=${asset.id}',
            error: error,
            stackTrace: stack,
          );
          if (context.mounted) {
            showMessage(context.t(LocaleKeys.productionFailed));
          }
        }
      });
    }

    Widget buildScopeControl() {
      if (isGlobal) {
        final scopeItems = <RevericSelectItem<String>>[
          RevericSelectItem(
            value: _globalScopeAll,
            label: context.t(LocaleKeys.assetLibraryScopeAll),
            icon: RevericIcons.folder_outlined,
          ),
          RevericSelectItem(
            value: _globalScopeShared,
            label: context.t(LocaleKeys.assetLibraryScopeShared),
            icon: RevericIcons.share_outlined,
          ),
          for (final work in works)
            RevericSelectItem(
              value: work.id,
              label: work.title,
              subtitle: switch (work.contentKind) {
                contentKindScreenplay => context.t(
                  LocaleKeys.libraryContentKindScreenplay,
                ),
                contentKindCanvas => context.t(
                  LocaleKeys.libraryContentKindCanvas,
                ),
                _ => context.t(LocaleKeys.libraryContentKindNovel),
              },
              icon: switch (work.contentKind) {
                contentKindScreenplay => RevericIcons.movie_outlined,
                contentKindCanvas => RevericIcons.flow_arrow,
                _ => RevericIcons.menu_book_rounded,
              },
            ),
        ];
        return SizedBox(
          width: RevericSizes.assetLibraryScopeSelectWidth,
          child: RevericSelect<String>(
            value: globalScope.value,
            items: scopeItems,
            compact: true,
            searchable: works.length > 6,
            onChanged: (next) {
              globalScope.value = next;
            },
          ),
        );
      }

      return RevericSegmentedControl<_WorkScopeMode>(
        selected: workScope.value,
        onChanged: (next) {
          workScope.value = next;
        },
        segments: [
          RevericSegment(
            value: _WorkScopeMode.current,
            label: context.t(LocaleKeys.assetLibraryScopeCurrent),
          ),
          RevericSegment(
            value: _WorkScopeMode.currentAndShared,
            label: context.t(LocaleKeys.assetLibraryScopeCurrentAndShared),
          ),
          RevericSegment(
            value: _WorkScopeMode.shared,
            label: context.t(LocaleKeys.assetLibraryScopeShared),
          ),
        ],
      );
    }

    final headerWidget = showHeader
        ? Container(
            key: headerGestureExclusionKey,
            height: compact
                ? RevericSizes.screenplayTopBarHeight
                : DesktopWindowFrame.titleBarHeight + RevericSpacing.md,
            padding: EdgeInsets.fromLTRB(
              compact ? RevericSpacing.lg : RevericSpacing.x4l,
              0,
              (compact ? RevericSpacing.sm : RevericSpacing.x4l) +
                  headerTrailingInset,
              0,
            ),
            decoration: BoxDecoration(
              color: compact
                  ? colors.surfaceContainer
                  : appChromeBackgroundColor(
                      colors,
                      backgroundActive,
                      colors.surfaceContainer,
                    ),
              border: Border(bottom: BorderSide(color: colors.borderSubtle)),
            ),
            child: Row(
              children: [
                RevericIcon(
                  RevericIcons.folder_outlined,
                  size: compact ? 16 : 18,
                  color: colors.accent,
                ),
                const SizedBox(width: RevericSpacing.sm),
                Text(
                  context.t(LocaleKeys.assetLibraryTitle),
                  style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                ),
                const SizedBox(width: RevericSpacing.sm),
                Text(
                  context.t(
                    LocaleKeys.assetLibraryTotalCount,
                    namedArgs: {'count': '$totalCount'},
                  ),
                  style: typo.uiTiny.copyWith(color: colors.textMuted),
                ),
                const Spacer(),
                RevericButton.primary(
                  label: context.t(LocaleKeys.commonImport),
                  icon: RevericIcons.upload_outlined,
                  size: RevericButtonSize.compact,
                  loading: importing.value,
                  onPressed: busy.value ? null : importMedia,
                ),
                if (onClose != null) ...[
                  const SizedBox(width: RevericSpacing.xs),
                  RevericIconButton(
                    icon: RevericIcons.close,
                    tooltip: context.t(LocaleKeys.commonClose),
                    onPressed: onClose,
                  ),
                ],
              ],
            ),
          )
        : null;

    void toggleStatus(_StatusFilter value) {
      statusFilter.value = statusFilter.value == value
          ? _StatusFilter.all
          : value;
    }

    final searchField = RevericSearchField(
      controller: search.controller,
      hint: context.t(LocaleKeys.assetLibrarySearchHint),
    );

    // 三个维度各自独立：范围、媒体类型（单选）、状态（可取消的开关），类型与状态用分隔线隔开。
    final filters = Wrap(
      spacing: RevericSpacing.sm,
      runSpacing: RevericSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        buildScopeControl(),
        for (final (type, label) in [
          (null, LocaleKeys.assetLibraryFilterAll),
          ('video', LocaleKeys.mediaVideos),
          ('image', LocaleKeys.mediaImages),
          ('audio', LocaleKeys.mediaAudio),
        ])
          RevericFilterChip(
            label: context.t(label),
            selected: typeFilter.value == type,
            onTap: () => typeFilter.value = type,
          ),
        Container(width: 1, height: 18, color: colors.borderSubtle),
        RevericFilterChip(
          label: context.t(LocaleKeys.assetLibraryFilterInLibrary),
          selected: statusFilter.value == _StatusFilter.inLibrary,
          onTap: () => toggleStatus(_StatusFilter.inLibrary),
        ),
        RevericFilterChip(
          label: context.t(LocaleKeys.assetLibraryFilterFavorites),
          selected: statusFilter.value == _StatusFilter.favorites,
          onTap: () => toggleStatus(_StatusFilter.favorites),
        ),
        if (!showHeader)
          RevericButton.primary(
            label: context.t(LocaleKeys.commonImport),
            icon: RevericIcons.upload_outlined,
            size: RevericButtonSize.compact,
            loading: importing.value,
            onPressed: busy.value ? null : importMedia,
          ),
      ],
    );

    // 常规模式搜索框固定在右侧；抽屉较窄，搜索框单独占一行，筛选在下方换行。
    final filterBar = Padding(
      padding: EdgeInsets.fromLTRB(
        compact ? RevericSpacing.md : RevericSpacing.x4l,
        RevericSpacing.md,
        compact ? RevericSpacing.md : RevericSpacing.x4l,
        RevericSpacing.md,
      ),
      child: compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                searchField,
                const SizedBox(height: RevericSpacing.sm),
                filters,
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: filters),
                const SizedBox(width: RevericSpacing.md),
                SizedBox(
                  width: RevericSizes.assetLibrarySearchWidth,
                  child: searchField,
                ),
              ],
            ),
    );

    Widget buildGridBody() {
      if (assetsSnap.hasError) {
        return Center(
          child: RevericPlaceholder.error(
            title: context.t(LocaleKeys.mediaLoadFailed),
          ),
        );
      }
      if (!assetsSnap.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      if (items.isEmpty && filtersActive) {
        return Center(
          child: RevericPlaceholder.empty(
            icon: RevericIcons.search,
            title: context.t(LocaleKeys.mediaEmpty),
            action: RevericButton.secondary(
              label: context.t(LocaleKeys.libraryClearFilters),
              size: RevericButtonSize.compact,
              onPressed: () {
                typeFilter.value = null;
                statusFilter.value = _StatusFilter.all;
                search.controller.clear();
              },
            ),
          ),
        );
      }
      if (items.isEmpty) {
        return Center(
          child: RevericPlaceholder.empty(
            icon: RevericIcons.folder_outlined,
            title: context.t(LocaleKeys.assetLibraryEmpty),
            description: context.t(LocaleKeys.assetLibraryEmptyHint),
            action: RevericButton.secondary(
              label: context.t(LocaleKeys.commonImport),
              icon: RevericIcons.upload_outlined,
              size: RevericButtonSize.compact,
              onPressed: busy.value ? null : importMedia,
            ),
          ),
        );
      }

      final padding = compact
          ? const EdgeInsets.fromLTRB(
              RevericSpacing.md,
              0,
              RevericSpacing.md,
              RevericSpacing.lg,
            )
          : const EdgeInsets.fromLTRB(
              RevericSpacing.x4l,
              0,
              RevericSpacing.x4l,
              RevericSpacing.x4l,
            );

      // 滚到底部附近时自动续页；只在上一页已到齐时触发，避免一次滚动连加多页。
      bool loadMoreNearEnd(ScrollNotification notification) {
        if (hasMore &&
            items.length >= limit.value &&
            notification.metrics.extentAfter <
                RevericSizes.assetLibraryCardHeight * 2) {
          limit.value += pageSize;
        }
        return false;
      }

      return NotificationListener<ScrollNotification>(
        onNotification: loadMoreNearEnd,
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: padding,
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: compact
                      ? RevericSizes.assetLibraryCardMaxWidthCompact
                      : RevericSizes.assetLibraryCardMaxWidth,
                  mainAxisExtent: compact
                      ? RevericSizes.assetLibraryCardHeightCompact
                      : RevericSizes.assetLibraryCardHeight,
                  mainAxisSpacing: RevericSpacing.md,
                  crossAxisSpacing: RevericSpacing.md,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final asset = items[index];
                  final protectedBuiltin = asset.isProtectedBuiltin;
                  final canShare = asset.novelId != null;
                  final canOpenWork =
                      onOpenWork != null &&
                      asset.novelId != null &&
                      workById.containsKey(asset.novelId);
                  return AssetLibraryCard(
                    key: ValueKey('asset_library_card_${asset.id}'),
                    asset: asset,
                    sourceLabel: sourceLabelFor(asset),
                    selected: selectedId.value == asset.id,
                    showInLibraryBadge:
                        statusFilter.value != _StatusFilter.inLibrary,
                    onSelect: () {
                      selectedId.value = asset.id;
                    },
                    onPreview: () {
                      unawaited(openPreview(asset));
                    },
                    onToggleLibrary: protectedBuiltin
                        ? null
                        : () {
                            unawaited(toggleLibrary(asset));
                          },
                    onToggleFavorite: () {
                      unawaited(toggleFavorite(asset));
                    },
                    onShareGlobal: canShare
                        ? () {
                            unawaited(shareGlobally(asset));
                          }
                        : null,
                    onExport: () {
                      unawaited(exportAsset(asset));
                    },
                    onOpenWork: canOpenWork
                        ? () {
                            onOpenWork!(asset.novelId!);
                          }
                        : null,
                    onAddToCanvas: onAddToCanvas != null
                        ? () {
                            unawaited(placeOnCanvas(asset));
                          }
                        : null,
                    onDelete: protectedBuiltin
                        ? null
                        : () {
                            unawaited(deleteAsset(asset));
                          },
                  );
                }, childCount: items.length),
              ),
            ),
            if (hasMore)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: RevericSpacing.x3l),
                  child: Center(
                    child: RevericButton.secondary(
                      label: context.t(LocaleKeys.assetLibraryLoadMore),
                      size: RevericButtonSize.compact,
                      onPressed: () {
                        limit.value += pageSize;
                      },
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?headerWidget,
        filterBar,
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: buildGridBody()),
              if (!compact && selectedAsset != null)
                AssetDetailPanel(
                  asset: selectedAsset,
                  sourceLabel: sourceLabelFor(selectedAsset),
                  busy: busy.value,
                  onClose: () {
                    selectedId.value = null;
                  },
                  onPreview: () {
                    unawaited(openPreview(selectedAsset));
                  },
                  onToggleLibrary: selectedAsset.isProtectedBuiltin
                      ? null
                      : () {
                          unawaited(toggleLibrary(selectedAsset));
                        },
                  onToggleFavorite: () {
                    unawaited(toggleFavorite(selectedAsset));
                  },
                  onShareGlobal: selectedAsset.novelId != null
                      ? () {
                          unawaited(shareGlobally(selectedAsset));
                        }
                      : null,
                  onExport: () {
                    unawaited(exportAsset(selectedAsset));
                  },
                  onOpenWork:
                      onOpenWork != null &&
                          selectedAsset.novelId != null &&
                          workById.containsKey(selectedAsset.novelId)
                      ? () {
                          onOpenWork!(selectedAsset.novelId!);
                        }
                      : null,
                  onAddToCanvas: onAddToCanvas != null
                      ? () {
                          unawaited(placeOnCanvas(selectedAsset));
                        }
                      : null,
                  onDelete: selectedAsset.isProtectedBuiltin
                      ? null
                      : () {
                          unawaited(deleteAsset(selectedAsset));
                        },
                ),
            ],
          ),
        ),
      ],
    );
  }
}
