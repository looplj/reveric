// 职责: 按作品来源解析制作画布与剧集的对应关系，装配分镜和历史结果。
// 关联文件:
//   lib/shared/services/remote_access/production.dart
//   lib/shared/providers/remote_reading.dart
//   lib/mobile/features/production/snapshot_binding.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../database/novel_content_database.dart';
import '../models/production/library_asset.dart';
import '../models/screenplay.dart';
import '../models/work_ref.dart';
import '../services/production/generation_tasks.dart';
import '../services/remote_access/production.dart';
import 'novel_providers.dart';
import 'production_canvas.dart';
import 'production_media.dart';
import 'remote_reading.dart';
import 'screenplay_providers.dart';
import 'storyboard.dart';

/// 只读取已经绑定的画布；未建立画布的剧集在首次创建后自动收到 ID。
final productionEpisodeCanvasProvider = StreamProvider.autoDispose
    .family<String?, EpisodeRef>((ref, episode) {
      final work = episode.work;
      if (work.source != localSource) {
        return watchRemoteReading(ref, work, remoteCanvasId, {
          'episodeId': episode.episodeId,
        });
      }
      if (episode.episodeId.isNotEmpty) {
        return ref
            .watch(screenplayQueriesProvider(work).future)
            .asStream()
            .asyncExpand(
              (queries) => queries
                  .watchEpisode(episode)
                  .map((row) => row?.canvasId)
                  .distinct(),
            );
      }
      return ref
          .watch(productionCanvasQueriesProvider(work).future)
          .asStream()
          .asyncMap((queries) async => (await queries.forEpisode(episode))?.id);
    });

final productionCanvasEpisodeProvider = StreamProvider.autoDispose
    .family<String?, CanvasRef>((ref, target) {
      final work = target.work;
      if (work.source != localSource) {
        return watchRemoteReading(ref, work, remoteEpisodeId, {
          'canvasId': target.canvasId,
        });
      }
      return ref
          .watch(productionCanvasQueriesProvider(work).future)
          .asStream()
          .asyncMap((queries) => queries.episodeIdForCanvas(target.canvasId));
    });

/// 直接返回已有订阅，画布、制作入口和分镜列表共用同一份数据。
ProviderListenable<AsyncValue<List<ProductionClipRow>>>
productionStoryboardShotsProvider(EpisodeRef episode) =>
    episode.work.source == localSource
    ? storyboardShotsProvider(episode)
    : remoteStoryboardShotsProvider(episode);

ProviderListenable<AsyncValue<List<ScreenplaySceneSummary>>>
productionSceneHeadersProvider(EpisodeRef episode) =>
    episode.work.source == localSource
    ? screenplayScenesProvider(episode.work, episode.episodeId)
    : remoteSceneHeadersProvider(episode);

final remoteStoryboardShotsProvider = StreamProvider.autoDispose
    .family<List<ProductionClipRow>, EpisodeRef>(
      (ref, t) => watchRemoteReading(ref, t.work, remoteShots, {
        'episodeId': t.episodeId,
      }),
    );

final remoteSceneHeadersProvider = StreamProvider.autoDispose
    .family<List<ScreenplaySceneSummary>, EpisodeRef>(
      (ref, t) => watchRemoteReading(ref, t.work, remoteSceneHeaders, {
        'episodeId': t.episodeId,
      }),
    );

final productionClipResultsProvider = StreamProvider.autoDispose
    .family<List<String>, ProductionClipRef>((ref, target) {
      final work = target.work;
      if (work.source != localSource) {
        return watchRemoteReading(ref, work, remoteClipResults, {
          'clipId': target.clipId,
        });
      }
      return LocalProductionGenerationTasks(
            ref.watch(appDatabaseProvider),
            work,
          )
          .watchSource(target.clipId)
          .map(
            (rows) =>
                rows.map((r) => r.resultAssetId).nonNulls.toSet().toList(),
          );
    });

/// 画布和结果弹层复用一份按 ID 索引的素材目录。
final productionAssetsProvider = Provider.autoDispose
    .family<AsyncValue<Map<String, LibraryAsset>>, WorkRef>(
      (ref, work) => ref
          .watch(mediaAssetsProvider(work))
          .whenData((items) => {for (final item in items) item.id: item}),
      dependencies: [mediaAssetsProvider],
    );
