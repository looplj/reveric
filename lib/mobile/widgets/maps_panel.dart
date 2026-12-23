// 职责: 移动端地图分区列表 — 每个世界一张卡片（已出图显示缩略图，未出图显示占位），
//       编辑时进入地图工作台；只读时可查看地图、子地图与地点详情。
// 关联文件:
//   lib/mobile/features/map/studio_page.dart
//   lib/mobile/widgets/section_scaffold.dart
//   lib/mobile/widgets/delete_confirm.dart
//   lib/shared/models/map_studio_nav.dart
//   lib/shared/models/map_studio_models.dart
//   lib/shared/providers/map_studio_providers.dart
//   lib/shared/providers/maps_providers.dart
//   lib/shared/database/novel_content_database.dart
//   lib/shared/theme/theme.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/map_editor.json
//   assets/translations/zh-CN/map_editor.json
//   assets/translations/en/workspace.json
//   assets/translations/zh-CN/workspace.json
//   assets/translations/en/mobile.json
//   assets/translations/zh-CN/mobile.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/state-management.md
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
//   .agents/rules/i18n.md
//   .agents/rules/file-access.md
import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../shared/providers/screenplay_providers.dart';
import '../../shared/models/work_ref.dart';
import '../../shared/database/novel_content_database.dart';
import '../../shared/localization/app_localization.dart';
import '../../shared/localization/locale_keys.dart';
import '../../shared/models/map_studio_models.dart';
import '../../shared/models/map_studio_nav.dart';
import '../../shared/providers/maps_providers.dart';
import '../../shared/providers/map_studio_providers.dart';
import '../../shared/theme/theme.dart';
import '../../shared/widgets/screenplay/labels.dart';
import '../features/map/studio_page.dart';
import 'delete_confirm.dart';
import 'section_scaffold.dart';
import 'section_chips.dart';

class MobileMapsPanel extends HookConsumerWidget {
  const MobileMapsPanel({
    super.key,
    required this.work,
    required this.onReadMap,
    required this.onReadLocation,
    required this.databasePath,
    required this.onCreate,
  });

  final WorkRef work;
  final String? databasePath;
  final ValueChanged<NovelMap>? onReadMap;
  final ValueChanged<Location>? onReadLocation;

  /// 新建世界入口由标题栏右上角承载；空状态引导按钮复用同一回调。
  final VoidCallback? onCreate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = useState(0);
    final locationsAsync = ref.watch(locationsProvider(work));
    final locations = locationsAsync.value ?? const <Location>[];
    final mapsAsync = ref.watch(mapsProvider(work));
    final maps = mapsAsync.value ?? const <NovelMap>[];
    if ((locationsAsync.hasError && !locationsAsync.hasValue) ||
        (mapsAsync.hasError && !mapsAsync.hasValue)) {
      return Center(child: Text(context.t(LocaleKeys.mapEditorLoadFailed)));
    }

    if ((locationsAsync.isLoading && locations.isEmpty) ||
        (mapsAsync.isLoading && maps.isEmpty)) {
      return const Center(child: CircularProgressIndicator());
    }

    final locationById = {
      for (final location in locations) location.id: location,
    };

    Future<void> deleteWorld(Location world) async {
      final container = ProviderScope.containerOf(context, listen: false);
      final confirmed = await showMobileDeleteConfirm(
        context,
        title: world.name,
        blockedReason: screenplayInUseBlockedReason(
          context,
          introKey: LocaleKeys.screenplayLocationInUse,
          references: ref
              .read(screenplaySceneQueriesProvider(work).future)
              .then(
                (queries) => queries.getLocationSceneReferences(work, world.id),
              ),
        ),
      );
      if (!confirmed) {
        return;
      }
      final commands = await container.read(mapCommandsProvider(work).future);
      await commands.deleteLocation((work: work, locationId: world.id));
    }

    // 编辑器按世界进入工作台；只读模式也列出子地图，直接打开对应预览。
    final readMap = onReadMap;
    final worlds = [...mapWorldsOf(locations)]
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    final mapByOwner = <String?, NovelMap>{
      for (final map in maps.reversed) map.locationId: map,
    };
    final counts = <String, int>{};
    for (final location in locations) {
      for (final parent in mapLocationAncestors(location.id, locationById)) {
        counts[parent.id] = (counts[parent.id] ?? 0) + 1;
      }
    }
    final readLocation = onReadLocation;
    final showLocations = readLocation != null && tab.value == 1;
    if (readMap == null && worlds.isEmpty) {
      return MobileSectionEmptyState(
        icon: RevericIcons.public,
        sectionLabel: context.t(LocaleKeys.workspaceMaps),
        hint: context.t(LocaleKeys.workspaceMapsHint),
        actionLabel: context.t(LocaleKeys.mapEditorCreateWorldTitle),
        onCreate: onCreate,
        actionKey: const ValueKey('mobile_maps_empty_create_button'),
      );
    }
    return MobileSectionListScaffold(
      header: readLocation == null
          ? null
          : MobileSectionChips(
              labels: [
                context.t(LocaleKeys.workspaceMaps),
                context.t(LocaleKeys.screenplayLocations),
              ],
              selectedIndex: tab.value,
              onSelect: (index) => tab.value = index,
            ),
      createLabel: context.t(LocaleKeys.mapEditorCreateWorldTitle),
      onCreate: onCreate,
      showCreateBar: false,
      emptyIcon: RevericIcons.public,
      emptySectionLabel: context.t(
        showLocations
            ? LocaleKeys.screenplayLocations
            : LocaleKeys.workspaceMaps,
      ),
      emptyHint: context.t(LocaleKeys.commonNone),
      itemCount: showLocations
          ? locations.length
          : readMap != null
          ? maps.length
          : worlds.length,
      itemBuilder: (context, index) {
        if (showLocations) {
          final place = locations[index];
          return MobileSectionCard(
            onTap: () => readLocation(place),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  place.name,
                  style: RevericTheme.typographyOf(context).uiSemibold,
                ),
                if (place.description.trim().isNotEmpty)
                  MobileSectionPreviewText(
                    preview: place.description,
                    emptyPlaceholder: context.t(LocaleKeys.commonNone),
                  ),
              ],
            ),
          );
        }
        if (readMap != null) {
          final map = maps[index];
          return _WorldCard(
            key: ValueKey(map.id),
            title: map.name,
            work: work,
            map: map,
            placeCount: counts[map.locationId] ?? 0,
            onTap: () => readMap(map),
          );
        }
        final world = worlds[index];
        return _WorldCard(
          key: ValueKey('mobile_maps_world_${world.id}'),
          title: world.name,
          work: work,
          map: mapByOwner[world.id],
          placeCount: counts[world.id] ?? 0,
          onTap: () => openMobileMapStudioPage(
            context,
            novelId: work.workId,
            databasePath: databasePath!,
            worldId: world.id,
          ),
          onDelete: () => deleteWorld(world),
        );
      },
    );
  }
}

class _WorldCard extends StatelessWidget {
  const _WorldCard({
    required this.title,
    super.key,
    required this.work,
    required this.map,
    required this.placeCount,
    required this.onTap,
    this.onDelete,
  });

  final String title;
  final WorkRef work;
  final NovelMap? map;
  final int placeCount;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final map = this.map;
    final settings = MapStudioSettings.fromMap(map?.settings);
    return MobileSectionCard(
      onTap: onTap,
      onDelete: onDelete,
      deleteLabel: context.t(LocaleKeys.commonDelete),
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(RevericRadius.large - 1),
            ),
            child: AspectRatio(
              aspectRatio: 16 / 10,
              child: ColoredBox(
                color: colors.surfaceDim,
                child: map == null || !settings.hasImage
                    ? const _ThumbnailPlaceholder()
                    : _WorldThumbnail(
                        target: (work: work, mapId: map.id),
                        version: settings.version,
                      ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(RevericSpacing.lg),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: typo.uiSemibold.copyWith(
                          color: colors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        context.t(
                          LocaleKeys.mobileEditorSubLocationCount,
                          namedArgs: {'count': '$placeCount'},
                        ),
                        style: typo.uiTiny.copyWith(color: colors.textMuted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: RevericSpacing.sm),
                map == null || !settings.hasImage
                    ? MobileSectionTagChip(
                        label: context.t(LocaleKeys.mapEditorStudioNotDrawn),
                        backgroundColor: colors.accent.withValues(alpha: 0.12),
                        foregroundColor: colors.accent,
                      )
                    : Text(
                        context
                            .t(LocaleKeys.mapEditorStudioVersionLabel)
                            .replaceFirst('{n}', '${settings.version}'),
                        style: typo.uiTiny.copyWith(color: colors.textSubtle),
                      ),
                const SizedBox(width: RevericSpacing.xs),
                const MobileSectionTrailingChevron(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WorldThumbnail extends ConsumerWidget {
  const _WorldThumbnail({required this.target, required this.version});

  final MapRef target;
  final int version;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final image = ref.watch(
      mapImageBytesProvider((target: target, version: version)),
    );
    final bytes = image.asData?.value;
    if (bytes == null) {
      return image.isLoading
          ? const SizedBox.shrink()
          : const _ThumbnailPlaceholder();
    }
    return LayoutBuilder(
      builder: (context, constraints) => Image.memory(
        bytes,
        fit: BoxFit.cover,
        // 列表里只要缩略图，按显示宽度解码，别把整张 4K 地图读进内存。
        cacheWidth:
            (constraints.maxWidth * MediaQuery.devicePixelRatioOf(context))
                .round(),
        errorBuilder: (_, _, _) => const _ThumbnailPlaceholder(),
      ),
    );
  }
}

class _ThumbnailPlaceholder extends StatelessWidget {
  const _ThumbnailPlaceholder();

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return Padding(
      padding: const EdgeInsets.all(RevericSpacing.md),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(RevericRadius.large),
          border: Border.all(color: colors.border),
        ),
        child: Center(
          child: RevericIcon(
            RevericIcons.map_outlined,
            size: 30,
            color: colors.textSubtle,
          ),
        ),
      ),
    );
  }
}
