// 职责: 装配媒体导入、探测编码、单播放器、自定义风格依赖及统一资产列表流。
// 关联文件:
//   lib/shared/services/production/library_service.dart
//   lib/shared/services/production/media_service.dart
//   lib/shared/services/production/ffmpeg_runner.dart
//   lib/shared/services/production/playback_service.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
//   .agents/rules/service-naming.md

import 'dart:async';
import 'dart:io';
import '../models/production/library_asset.dart';
import '../models/work_ref.dart';
import '../services/production/asset_commands.dart';
import '../services/production/asset_queries.dart';
import '../utils/storage_paths.dart';
import '../services/production/canvas_service.dart';
import '../services/production/library_service.dart';
import '../services/production/style_service.dart';
import 'novel_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/production/ffmpeg_runner.dart';
import '../services/production/media_service.dart';
import '../services/production/playback_service.dart';

final mediaServiceProvider = Provider<MediaService>(
  (ref) => MediaService(FfmpegRunner()),
);
final productionStyleServiceProvider = Provider<ProductionStyleService>(
  (ref) => ProductionStyleService(ref.watch(appDatabaseProvider)),
);
final playbackServiceProvider = Provider<PlaybackService>((ref) {
  final service = PlaybackService();
  ref.onDispose(() => unawaited(service.dispose()));
  return service;
});

final mediaLibraryServiceProvider = Provider<MediaLibraryService>(
  (ref) => MediaLibraryService(
    ref.watch(appDatabaseProvider),
    ref.watch(mediaServiceProvider),
    Directory(RevericPaths.fileWorkspaceParent),
  ),
);

final assetQueriesProvider = Provider.autoDispose
    .family<AssetQueries, SourceRef>((ref, source) {
      if (source != localSource) {
        throw StateError('workspace.source_unavailable');
      }
      return LocalAssetQueries(ref.watch(appDatabaseProvider));
    }, dependencies: const []);

final assetCommandsProvider = Provider.autoDispose
    .family<AssetCommands, SourceRef>((ref, source) {
      if (source != localSource) {
        throw StateError('workspace.read_only');
      }
      return LocalAssetCommands(ref.watch(mediaLibraryServiceProvider));
    });

final libraryAssetProvider = StreamProvider.autoDispose
    .family<LibraryAsset?, AssetRef>(
      (ref, asset) =>
          ref.watch(assetQueriesProvider(asset.source)).watchAsset(asset),
      dependencies: [assetQueriesProvider],
    );

final mediaAssetsProvider = StreamProvider.autoDispose
    .family<List<LibraryAsset>, WorkRef>(
      (ref, work) => ref
          .watch(assetQueriesProvider(work.source))
          .watchAvailable(work.source, work: work),
      dependencies: [assetQueriesProvider],
    );

/// 剪辑时间线在本机按作品解析素材文件，工作区不直接接触数据库。
final workAssetFilesProvider = Provider.autoDispose
    .family<LocalWorkAssets, WorkRef>((ref, work) {
      if (work.source != localSource) {
        throw StateError('workspace.source_unavailable');
      }
      return LocalWorkAssets(ref.watch(appDatabaseProvider), work);
    });

/// 已打开的本机画布可能是画廊沙箱，必须沿用它自己的素材库。
extension CanvasAssetAccess on ProductionCanvasService {
  AssetQueries get libraryQueries => LocalAssetQueries(library.database);

  LocalWorkAssets get workAssets =>
      LocalWorkAssets(library.database, localWorkRef(novelId));

  AssetCommands get assetCommands => LocalAssetCommands(library);
}
