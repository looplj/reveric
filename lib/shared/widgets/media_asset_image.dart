// 职责: 按资产 id 显示本地图片，资产或文件缺失时显示占位。
// 关联文件:
//   lib/shared/providers/asset_resources.dart
//   lib/shared/providers/production_media.dart
//   lib/shared/widgets/production/asset_thumbnail.dart
//   lib/shared/widgets/character_avatar.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md

import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../models/content_kind.dart';
import '../models/novel.dart';
import '../models/work_ref.dart';
import '../providers/production_media.dart';
import '../providers/asset_resources.dart';
import 'production/asset_thumbnail.dart' show AssetFileImage;

final mediaAssetFileProvider = Provider.autoDispose
    .family<AssetFileImage?, AssetRef>((ref, asset) {
      final item = ref.watch(libraryAssetProvider(asset)).value;
      if (item == null) {
        return null;
      }
      final file = ref.watch(assetFileProvider(item.resource)).value;
      return file == null ? null : AssetFileImage(file, item.resource);
    }, dependencies: [libraryAssetProvider, assetFileProvider]);

/// 已有封面和编辑器使用当前设备的可读文件，读取租约随订阅释放。
String? watchMediaAssetFile(
  WidgetRef ref,
  String? assetId, {
  SourceRef source = localSource,
}) => assetId == null || assetId.isEmpty
    ? null
    : ref
          .watch(mediaAssetFileProvider((source: source, assetId: assetId)))
          ?.file
          .path;

final latestWorkImageFileProvider = StreamProvider.autoDispose
    .family<AssetRef?, WorkRef>(
      (ref, work) => ref
          .watch(assetQueriesProvider(work.source))
          .watchLatestImage(work)
          .map((asset) => asset?.ref),
      dependencies: [assetQueriesProvider],
    );

/// 作品封面文件；画布没设封面时退到画布里最近的一张图，作为内容预览。
String? watchWorkCoverFile(
  WidgetRef ref,
  Novel work, {
  SourceRef source = localSource,
}) =>
    watchMediaAssetFile(ref, work.coverAssetId, source: source) ??
    (work.contentKind == contentKindCanvas
        ? watchMediaAssetFile(
            ref,
            ref
                .watch(
                  latestWorkImageFileProvider((
                    source: source,
                    workId: work.id,
                  )),
                )
                .value
                ?.assetId,
            source: source,
          )
        : null);

class MediaAssetImage extends ConsumerWidget {
  const MediaAssetImage({
    super.key,
    required this.assetId,
    this.source = localSource,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.cacheWidth,
    this.placeholder = const SizedBox.shrink(),
  });

  final String? assetId;
  final SourceRef source;
  final BoxFit fit;
  final double? width;
  final double? height;
  final int? cacheWidth;

  /// 资产不存在、已删除或文件缺失时显示。
  final Widget placeholder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = assetId;
    final image = id == null || id.isEmpty
        ? null
        : ref.watch(mediaAssetFileProvider((source: source, assetId: id)));
    if (image == null) {
      return placeholder;
    }
    return Image(
      image: ResizeImage.resizeIfNeeded(cacheWidth, null, image),
      fit: fit,
      width: width,
      height: height,
      errorBuilder: (_, _, _) => placeholder,
    );
  }
}
