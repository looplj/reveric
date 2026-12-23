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
import 'remote_reading.dart';
import '../services/screenplay_commands.dart';
import '../services/screenplay_queries.dart';
import '../services/screenplay_service.dart';
import 'novel_providers.dart';

export 'screenplay_outline_providers.dart';
export 'screenplay_scene_providers.dart';

part 'screenplay_providers.g.dart';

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
      if (target.work.source != localSource) {
        yield* watchRemoteReading(ref, target.work, remoteCounts, {
          'screenplayId': target.screenplayId,
        });
        return;
      }
      final queries = await ref.watch(
        screenplayQueriesProvider(target.work).future,
      );
      yield* queries.watchCounts(target);
    });

@riverpod
Stream<ScreenplayRow?> screenplayRoot(Ref ref, WorkRef work) async* {
  if (work.source != localSource) {
    yield* watchRemoteReading(ref, work, remoteRoot);
    return;
  }
  final queries = await ref.watch(screenplayQueriesProvider(work).future);
  yield* queries.watchRoot(work);
}

@riverpod
Stream<List<ScreenplaySeasonRow>> screenplaySeasons(
  Ref ref,
  WorkRef work,
  String screenplayId,
) async* {
  if (work.source != localSource) {
    yield* watchRemoteReading(ref, work, remoteSeasons, {
      'screenplayId': screenplayId,
    });
    return;
  }
  final queries = await ref.watch(screenplayQueriesProvider(work).future);
  yield* queries.watchSeasons((work: work, screenplayId: screenplayId));
}

@riverpod
Stream<List<ScreenplayEpisodeRow>> screenplayEpisodes(
  Ref ref,
  WorkRef work,
  String seasonId,
) async* {
  if (work.source != localSource) {
    yield* watchRemoteReading(ref, work, remoteEpisodes, {
      'seasonId': seasonId,
    });
    return;
  }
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
  if (work.source != localSource) {
    yield* watchRemoteReading(ref, work, remoteSeriesEpisodes, {
      'screenplayId': screenplayId,
    });
    return;
  }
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
Stream<ScreenplayOverview> screenplayOverview(
  Ref ref,
  WorkRef work,
  String screenplayId, {
  String? seasonId,
}) async* {
  if (work.source != localSource) {
    yield* watchRemoteReading(ref, work, remoteOverview, {
      'screenplayId': screenplayId,
      'seasonId': seasonId,
    });
    return;
  }
  final queries = await ref.watch(screenplayQueriesProvider(work).future);
  yield* queries.watchOverview((
    work: work,
    screenplayId: screenplayId,
  ), seasonId: seasonId);
}
