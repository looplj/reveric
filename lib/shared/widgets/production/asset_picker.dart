// 职责: 资产库选择弹窗 — 列出已收进资产库的素材，按类型筛选、单选或移出，可就地导入媒体文件。
// 关联文件:
//   lib/shared/widgets/production/support.dart
//   lib/shared/widgets/production/node_card.dart
//   lib/shared/providers/production_media.dart
//   lib/shared/widgets/production/asset_thumbnail.dart
//   lib/shared/components/reveric_dialog.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/assets.json
//   assets/translations/zh-CN/assets.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/file-access.md

import '../../models/optional.dart';
import '../../models/production/library_asset.dart';
import '../../models/production/asset_content.dart';
import '../../providers/production_media.dart';
import 'platform_adapter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../models/work_ref.dart';
import '../../providers/novel_providers.dart';
import '../../models/production/builtin_voices.dart';
import '../../components/reveric_button.dart';
import 'panel.dart';
import '../../components/reveric_filter_chip.dart';
import '../../components/reveric_more_menu_button.dart';
import '../../models/novel.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../logger/app_logger.dart';
import '../../theme/theme.dart';
import 'library_menu_item.dart';
import 'asset_thumbnail.dart';
import 'asset_picker_grid.dart';
import 'support.dart' show productionRun;

final _log = AppLogger.forModule('Production');

/// 类型标签顺序与文案；只列调用方允许的类型。
const _typeLabels = {
  'image': LocaleKeys.mediaImages,
  'video': LocaleKeys.mediaVideos,
  'audio': LocaleKeys.mediaAudio,
};

const _mediaExtensions = {
  'image': ['png', 'jpg', 'jpeg', 'webp'],
  'video': ['mp4', 'mov'],
  'audio': ['mp3', 'wav', 'm4a'],
};

class ProductionAssetPicker extends HookConsumerWidget {
  const ProductionAssetPicker({
    super.key,
    required this.work,
    required this.types,
    this.confirmLabel,
    this.addToCanvas,
    this.readOnly = false,
  });
  final WorkRef work;
  final bool readOnly;
  final Set<String> types;

  /// 主按钮文案；默认「确认」。
  final String? confirmLabel;
  final Future<void> Function(LibraryAsset)? addToCanvas;

  static const double _width = 860;
  static const double _gridHeight = 440;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final showSources = readOnly || addToCanvas != null;
    final source = useState<String?>(work.workId);
    final tab = useState<String?>(null);
    final picked = useState<LibraryAsset?>(null);
    final importing = useState(false);
    final adding = useState(false);
    final sharedForPlacement = useState<String?>(null);
    final failure = useState<String?>(null);
    final queries = ref.watch(assetQueriesProvider(work.source));
    final workTypes = useStream(
      useMemoized(
        () => showSources ? queries.watchLibraryWorkTypes(work.source) : null,
        [queries, work.source, showSources],
      ),
      preserveState: false,
    );
    final works = showSources
        ? ref.watch(novelsProvider(work.source))
        : const AsyncData(<Novel>[]);
    bool hasAssets(String id, String? type) {
      final available = workTypes.data?[id];
      return available != null &&
          (type == null
              ? available.any(types.contains)
              : available.contains(type));
    }

    final otherWorks = [
      for (final other in works.value ?? const <Novel>[])
        if (other.id != work.workId && hasAssets(other.id, tab.value)) other,
    ];
    final loadFailed = workTypes.hasError || works.hasError;
    useEffect(() {
      if (loadFailed) {
        _log.error(
          'asset picker failed to load sources',
          error: workTypes.error ?? works.error,
          stackTrace: workTypes.hasError
              ? workTypes.stackTrace
              : works.stackTrace,
        );
      }
      return null;
    }, [workTypes.error, works.error]);
    final extensions = [
      if (!readOnly)
        for (final type in types) ...?_mediaExtensions[type],
    ];
    final selection = picked.value;
    // 翻页和切换筛选不应丢失选中项。就地导入的素材未必已收进库。
    final current = selection != null && selection.inLibrary
        ? ref.watch(libraryAssetProvider(selection.ref)).value
        : selection;
    final selected =
        current != null &&
            current.novelId == selection?.novelId &&
            current.inLibrary == selection?.inLibrary &&
            types.contains(current.type)
        ? current
        : null;
    final busy = importing.value || adding.value;

    bool needsSharing(LibraryAsset asset) =>
        showSources && asset.novelId != null && asset.novelId != work.workId;

    void chooseAsset(LibraryAsset? asset) {
      picked.value = asset;
      failure.value = null;
    }

    void chooseSource(String? novelId) {
      if (source.value != novelId) {
        source.value = novelId;
        chooseAsset(null);
      }
    }

    void chooseType(String? type) {
      if (busy || tab.value == type) {
        return;
      }
      tab.value = type;
      if (showSources) {
        chooseAsset(null);
        final activeSource = source.value;
        if (activeSource != null &&
            activeSource != work.workId &&
            !hasAssets(activeSource, type)) {
          source.value = work.workId;
        }
      }
    }

    Future<void> confirm(LibraryAsset asset) async {
      final place = addToCanvas;
      if (asset.ref.source != work.source ||
          (place == null && !asset.visibleIn(work))) {
        throw StateError('asset.work_mismatch');
      }
      if (place == null) {
        Navigator.pop(context, asset);
        return;
      }
      if (adding.value) {
        return;
      }
      adding.value = true;
      failure.value = null;
      final share = needsSharing(asset);
      var ready = asset;
      try {
        if (share) {
          ready = await ref
              .read(assetCommandsProvider(work.source))
              .share(
                asset.ref,
                owner: (source: work.source, workId: asset.novelId!),
              );
          if (!context.mounted) {
            return;
          }
          sharedForPlacement.value = ready.id;
          source.value = null;
          picked.value = ready;
        }
        await place(ready);
        if (context.mounted) {
          Navigator.pop(context, ready);
        }
      } catch (error, stack) {
        _log.error(
          'asset picker add failed id=${asset.id}',
          error: error,
          stackTrace: stack,
        );
        if (context.mounted) {
          failure.value = sharedForPlacement.value == asset.id
              ? LocaleKeys.productionAssetSharedPlacementFailed
              : share
              ? LocaleKeys.productionAssetShareFailed
              : LocaleKeys.productionFailed;
        }
      } finally {
        if (context.mounted) {
          adding.value = false;
        }
      }
    }

    Future<void> import() async {
      importing.value = true;
      try {
        final commands = ref.read(assetCommandsProvider(work.source));
        final asset = await productionPlatform(context).withPickedMedia(
          label: context.t(LocaleKeys.productionAssets),
          extensions: extensions,
          use: (files) async {
            if (files.isEmpty) {
              return null;
            }
            final file = files.single;
            return commands.importMedia(
              work.source,
              work: work,
              file: file.file,
              name: file.name,
              addToLibrary: false,
            );
          },
        );
        if (asset == null) {
          return;
        }
        if (context.mounted && types.contains(asset.type)) {
          tab.value = null;
          source.value = work.workId;
          chooseAsset(asset);
        }
      } catch (error, stack) {
        _log.error(
          'asset picker import failed',
          error: error,
          stackTrace: stack,
        );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.t(LocaleKeys.mediaImportFailed))),
          );
        }
      } finally {
        if (context.mounted) {
          importing.value = false;
        }
      }
    }

    final touch = ProductionPlatformAdapter.maybeOf(context)?.touch == true;
    final filter = AssetQueryFilter(
      novelId: showSources ? source.value : work.workId,
      sharedOnly: showSources && source.value == null,
      includeShared: !showSources,
      inLibraryOnly: true,
      type: tab.value,
      allowedTypes: types,
    );
    final grid = loadFailed
        ? Center(child: Text(context.t(LocaleKeys.productionAssetLoadFailed)))
        : showSources && (!works.hasValue || !workTypes.hasData)
        ? const Center(child: CircularProgressIndicator())
        : AssetPickerGrid(
            key: ValueKey((work.source, filter)),
            source: work.source,
            filter: filter,
            adaptiveColumns: showSources || touch,
            itemBuilder: (asset) {
              final isSelected = selected?.id == asset.id;
              final foreign = needsSharing(asset);
              return _Card(
                key: ValueKey(asset.id),
                asset: asset,
                selected: isSelected,
                onTap: readOnly
                    ? () => productionPlatform(context).previewAsset(
                        context,
                        asset: asset.ref,
                        work: (
                          source: work.source,
                          workId: asset.novelId ?? work.workId,
                        ),
                      )
                    : busy || (isSelected && foreign)
                    ? null
                    : isSelected
                    ? () => confirm(asset)
                    : () => chooseAsset(asset),
                canManage:
                    !readOnly && !busy && !foreign && !asset.isProtectedBuiltin,
              );
            },
          );

    final results = showSources
        ? LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 480) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        spacing: RevericSpacing.xs,
                        children: [
                          RevericFilterChip(
                            label: context.t(
                              LocaleKeys.productionAssetCurrentWork,
                            ),
                            selected: source.value == work.workId,
                            onTap: busy
                                ? null
                                : () => chooseSource(work.workId),
                          ),
                          RevericFilterChip(
                            label: context.t(LocaleKeys.productionAssetShared),
                            selected: source.value == null,
                            onTap: busy ? null : () => chooseSource(null),
                          ),
                          for (final other in otherWorks)
                            RevericFilterChip(
                              label: other.title,
                              selected: source.value == other.id,
                              onTap: busy ? null : () => chooseSource(other.id),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: RevericSpacing.sm),
                    Expanded(child: grid),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 156,
                    child: _AssetSourceTree(
                      currentWorkId: work.workId,
                      source: source.value,
                      works: otherWorks,
                      onChoose: busy ? null : chooseSource,
                    ),
                  ),
                  VerticalDivider(
                    width: RevericSpacing.x2l,
                    color: colors.borderSubtle,
                  ),
                  Expanded(child: grid),
                ],
              );
            },
          )
        : grid;
    final filters = <Widget>[
      RevericFilterChip(
        label: context.t(LocaleKeys.commonFilterAll),
        selected: tab.value == null,
        onTap: () => chooseType(null),
      ),
      for (final entry in _typeLabels.entries)
        if (types.contains(entry.key))
          RevericFilterChip(
            label: context.t(entry.value),
            selected: tab.value == entry.key,
            onTap: () => chooseType(entry.key),
          ),
    ];
    final dialog = ProductionPanel(
      width: _width,
      title: Text(context.t(LocaleKeys.productionAssets)),
      content: Padding(
        padding: touch
            ? const EdgeInsets.fromLTRB(
                RevericSpacing.md,
                RevericSpacing.sm,
                RevericSpacing.md,
                0,
              )
            : EdgeInsets.zero,
        child: SizedBox(
          width: touch ? double.infinity : _width,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (types.length > 1) ...[
                    Expanded(
                      child: touch
                          ? SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                spacing: RevericSpacing.xs,
                                children: filters,
                              ),
                            )
                          : Wrap(
                              spacing: RevericSpacing.xs,
                              runSpacing: RevericSpacing.xs,
                              children: filters,
                            ),
                    ),
                    if (extensions.isNotEmpty)
                      const SizedBox(width: RevericSpacing.sm),
                  ] else
                    const Spacer(),
                  if (extensions.isNotEmpty)
                    RevericButton.secondary(
                      label: context.t(LocaleKeys.commonImport),
                      icon: RevericIcons.upload,
                      loading: importing.value,
                      onPressed: busy ? null : import,
                    ),
                ],
              ),
              const SizedBox(height: RevericSpacing.lg),
              if (touch)
                Expanded(child: results)
              else
                SizedBox(height: _gridHeight, child: results),
              if (failure.value case final failureKey? when showSources) ...[
                const SizedBox(height: RevericSpacing.md),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    context.t(failureKey),
                    style: typo.uiSmall.copyWith(color: colors.error),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        RevericButton.secondary(
          label: context.t(
            readOnly ? LocaleKeys.commonClose : LocaleKeys.commonCancel,
          ),
          onPressed: adding.value ? null : () => Navigator.pop(context),
        ),
        if (!readOnly)
          RevericButton.primary(
            label: showSources
                ? context.t(
                    selected != null && needsSharing(selected)
                        ? LocaleKeys.productionAssetShareAndAdd
                        : LocaleKeys.productionAssetAddToCanvas,
                  )
                : confirmLabel ?? context.t(LocaleKeys.commonConfirm),
            loading: adding.value,
            onPressed: selected == null || busy
                ? null
                : () => confirm(selected),
          ),
      ],
    );
    return PopScope(canPop: !adding.value, child: dialog);
  }
}

class _AssetSourceTree extends HookWidget {
  const _AssetSourceTree({
    required this.currentWorkId,
    required this.source,
    required this.works,
    required this.onChoose,
  });

  final String currentWorkId;
  final String? source;
  final List<Novel> works;
  final ValueChanged<String?>? onChoose;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final expanded = useState(false);

    Widget row({
      required String label,
      required String icon,
      bool selected = false,
      bool nested = false,
      VoidCallback? onTap,
    }) => Semantics(
      selected: selected,
      child: Material(
        color: selected ? colors.selected : Colors.transparent,
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        child: InkWell(
          borderRadius: BorderRadius.circular(RevericRadius.medium),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              nested ? RevericSpacing.xl : RevericSpacing.sm,
              RevericSpacing.sm,
              RevericSpacing.sm,
              RevericSpacing.sm,
            ),
            child: Row(
              children: [
                RevericIcon(icon, size: 14, color: colors.textMuted),
                const SizedBox(width: RevericSpacing.sm),
                Expanded(
                  child: Tooltip(
                    message: label,
                    child: Text(
                      label,
                      style: typo.uiSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return ListView(
      primary: false,
      children: [
        row(
          label: context.t(LocaleKeys.productionAssetCurrentWork),
          icon: RevericIcons.folder_outlined,
          selected: source == currentWorkId,
          onTap: onChoose == null ? null : () => onChoose!(currentWorkId),
        ),
        row(
          label: context.t(LocaleKeys.productionAssetShared),
          icon: RevericIcons.stack,
          selected: source == null,
          onTap: onChoose == null ? null : () => onChoose!(null),
        ),
        row(
          label: context.t(LocaleKeys.productionAssetOtherWorks),
          icon: expanded.value
              ? RevericIcons.caret_down
              : RevericIcons.caret_right,
          onTap: works.isEmpty || onChoose == null
              ? null
              : () => expanded.value = !expanded.value,
        ),
        if (expanded.value)
          for (final work in works)
            row(
              label: work.title,
              icon: RevericIcons.folder_outlined,
              selected: source == work.id,
              nested: true,
              onTap: onChoose == null ? null : () => onChoose!(work.id),
            ),
      ],
    );
  }
}

/// 一张素材卡：缩略图、名称、类型 · 规格；在已选中的卡上再点一下直接选定。
class _Card extends HookConsumerWidget {
  const _Card({
    super.key,
    required this.asset,
    required this.selected,
    required this.onTap,
    required this.canManage,
  });
  final LibraryAsset asset;
  final bool selected;
  final VoidCallback? onTap;
  final bool canManage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final hovered = useState(false);
    final spec = switch (asset.content) {
      ImageAssetContent(:final width?, :final height?) ||
      VideoAssetContent(:final width?, :final height?) => '$width×$height',
      AudioAssetContent(:final durationMs?) ||
      VideoAssetContent(
        :final durationMs?,
      ) => '${(durationMs / 1000).toStringAsFixed(1)}s',
      _ => null,
    };
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: GestureDetector(
        // 不用 onDoubleTap：它会把单击延迟到双击超时之后，选中反馈发钝。
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(RevericRadius.large),
            border: Border.all(
              color: selected
                  ? colors.accent
                  : hovered.value
                  ? colors.borderInput
                  : colors.borderSubtle,
            ),
            boxShadow: [
              if (selected)
                BoxShadow(
                  color: colors.accent.withValues(alpha: .3),
                  spreadRadius: 2,
                ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(RevericRadius.medium),
                      child: AssetLibraryThumbnail(asset: asset),
                    ),
                    if (hovered.value && canManage)
                      Positioned(
                        top: RevericSpacing.xxs,
                        right: RevericSpacing.xxs,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.surface,
                            borderRadius: BorderRadius.circular(
                              RevericRadius.small,
                            ),
                          ),
                          child: RevericMoreMenuButton(
                            iconSize: 16,
                            entries: () => [
                              assetLibraryMenuItem(
                                context,
                                inLibrary: asset.inLibrary,
                                onToggle: () => productionRun(
                                  context,
                                  () => ref
                                      .read(
                                        assetCommandsProvider(asset.ref.source),
                                      )
                                      .update(
                                        asset.ref,
                                        ownerId: asset.novelId,
                                        inLibrary: const Optional.present(
                                          false,
                                        ),
                                      ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: RevericSpacing.xs),
              Text(
                switch (builtinVoiceByAssetId(asset.id)) {
                  final voice? => context.t(voice.nameKey),
                  null => asset.name,
                },
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: typo.uiSmallSemibold.copyWith(color: colors.textPrimary),
              ),
              Text(
                [
                  context.t(_typeLabels[asset.type] ?? LocaleKeys.mediaTitle),
                  ?spec,
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: typo.uiTiny.copyWith(color: colors.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
