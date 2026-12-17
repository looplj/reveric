// 职责: 按作品身份装配剧本结构的读写契约和自动释放的订阅。
// 关联文件:
//   lib/shared/providers/novel_providers.dart
//   lib/shared/services/screenplay_service.dart
//   lib/shared/database/novel_content_daos/screenplay_dao.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
//   .agents/rules/service-naming.md

import 'package:flutter_riverpod/flutter_riverpod.dart'
    show FutureProvider, StreamProvider;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../database/novel_content_database.dart';
import '../models/screenplay.dart';
import '../models/work_ref.dart';
import '../models/screenplay_element.dart';
import '../services/screenplay_commands.dart';
import '../services/screenplay_queries.dart';
import '../services/screenplay_service.dart';
import 'novel_providers.dart';

part 'screenplay_providers.g.dart';

@riverpod
ScreenplayService screenplayService(
  Ref ref,
  String databasePath, {
  String? novelId,
}) {
  return ScreenplayService(
    ref.watch(novelContentDatabaseProvider(databasePath)),
    novelWriteService: novelId == null
        ? null
        : ref.watch(novelWriteServiceProvider),
    novelId: novelId,
  );
}

final resolvedScreenplayServiceProvider = FutureProvider.autoDispose
    .family<ScreenplayService, WorkRef>((ref, work) async {
      if (work.source != localSource) {
        throw StateError('workspace.read_only');
      }
      final lease = ref.keepAlive();
      try {
        final content = await ref.watch(
          resolvedWorkContentProvider(work).future,
        );
        return content.screenplayService;
      } finally {
        lease.close();
      }
    });

final screenplayQueriesProvider = FutureProvider.autoDispose
    .family<ScreenplayQueries, WorkRef>((ref, work) async {
      final lease = ref.keepAlive();
      try {
        return LocalScreenplayQueries(
          await ref.watch(resolvedWorkContentProvider(work).future),
        );
      } finally {
        lease.close();
      }
    });

final screenplayCommandsProvider = FutureProvider.autoDispose
    .family<ScreenplayCommands, WorkRef>((ref, work) async {
      final lease = ref.keepAlive();
      try {
        return LocalScreenplayCommands(
          await ref.watch(resolvedScreenplayServiceProvider(work).future),
        );
      } finally {
        lease.close();
      }
    });

final screenplayCountsProvider = StreamProvider.autoDispose
    .family<({int seasonCount, int episodeCount}), ScreenplayRef>((
      ref,
      target,
    ) async* {
      final queries = await ref.watch(
        screenplayQueriesProvider(target.work).future,
      );
      yield* queries.watchCounts(target);
    });

@riverpod
Stream<ScreenplayRow?> screenplayRoot(Ref ref, WorkRef work) async* {
  final queries = await ref.watch(screenplayQueriesProvider(work).future);
  yield* queries.watchRoot(work);
}

@riverpod
Stream<List<ScreenplaySeasonRow>> screenplaySeasons(
  Ref ref,
  WorkRef work,
  String screenplayId,
) async* {
  final queries = await ref.watch(screenplayQueriesProvider(work).future);
  yield* queries.watchSeasons((work: work, screenplayId: screenplayId));
}

@riverpod
Stream<List<ScreenplayEpisodeRow>> screenplayEpisodes(
  Ref ref,
  WorkRef work,
  String seasonId,
) async* {
  final queries = await ref.watch(screenplayQueriesProvider(work).future);
  yield* queries.watchEpisodes((work: work, seasonId: seasonId));
}

/// 整剧的集，一条流覆盖所有季，供需要全剧目录的场景使用。
@riverpod
Stream<List<ScreenplayEpisodeRow>> screenplayEpisodesOfScreenplay(
  Ref ref,
  WorkRef work,
  String screenplayId,
) async* {
  final queries = await ref.watch(screenplayQueriesProvider(work).future);
  yield* queries.watchEpisodesOfScreenplay((
    work: work,
    screenplayId: screenplayId,
  ));
}

@riverpod
Stream<ScreenplayEpisodeRow?> screenplayEpisode(
  Ref ref,
  WorkRef work,
  String episodeId,
) async* {
  final queries = await ref.watch(screenplayQueriesProvider(work).future);
  yield* queries.watchEpisode((work: work, episodeId: episodeId));
}

@riverpod
Stream<List<ScreenplaySceneSummary>> screenplayScenes(
  Ref ref,
  String databasePath,
  String episodeId,
) {
  return ref
      .watch(novelContentDatabaseProvider(databasePath))
      .screenplayDao
      .watchScenes(episodeId);
}

/// 整剧场次，按 episodeId 分组，一条流替代逐集订阅。
@riverpod
Stream<Map<String, List<ScreenplaySceneSummary>>> screenplayScenesOfScreenplay(
  Ref ref,
  WorkRef work,
  String screenplayId,
) async* {
  final content = await ref.watch(resolvedWorkContentProvider(work).future);
  yield* content.database.screenplayDao.watchScenesOfScreenplay(screenplayId);
}

@riverpod
Stream<List<ScreenplayOutlineEntry>> screenplayOutline(
  Ref ref,
  String databasePath,
  String episodeId,
) {
  return ref
      .watch(novelContentDatabaseProvider(databasePath))
      .screenplayDao
      .watchOutline(episodeId);
}

@riverpod
Stream<List<ScreenplayBeatSummary>> screenplayBeats(
  Ref ref,
  String databasePath,
  String episodeId,
) {
  return ref
      .watch(novelContentDatabaseProvider(databasePath))
      .screenplayDao
      .watchBeats(episodeId);
}

@riverpod
Stream<List<ScreenplayAppearanceMatrixRow>> screenplayAppearanceMatrix(
  Ref ref,
  String databasePath,
  String episodeId,
) {
  return ref
      .watch(novelContentDatabaseProvider(databasePath))
      .screenplayDao
      .watchAppearanceMatrix(episodeId);
}

@riverpod
Stream<List<ScreenplayElement>> screenplaySceneElements(
  Ref ref,
  String databasePath,
  String sceneId,
) {
  return ref
      .watch(novelContentDatabaseProvider(databasePath))
      .screenplayDao
      .watchElements(sceneId);
}

@riverpod
Stream<ScreenplayOverview> screenplayOverview(
  Ref ref,
  WorkRef work,
  String screenplayId, {
  String? seasonId,
}) async* {
  final queries = await ref.watch(screenplayQueriesProvider(work).future);
  yield* queries.watchOverview((
    work: work,
    screenplayId: screenplayId,
  ), seasonId: seasonId);
}

@riverpod
Stream<List<EpisodeScriptScenePreview>> screenplayEpisodeScriptPreview(
  Ref ref,
  String databasePath,
  String episodeId,
) {
  return ref
      .watch(novelContentDatabaseProvider(databasePath))
      .screenplayDao
      .watchEpisodeScriptPreview(episodeId);
}
