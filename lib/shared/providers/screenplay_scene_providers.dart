// 职责: 按作品身份装配剧本场次读写和分集正文订阅。
// 关联文件:
//   lib/shared/providers/screenplay_providers.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/services/screenplay_scene_queries.dart
//   lib/shared/services/screenplay_scene_commands.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../models/screenplay.dart';
import '../models/screenplay_document.dart';
import '../models/screenplay_element.dart';
import '../models/work_ref.dart';
import 'remote_reading.dart';
import '../services/screenplay_scene_commands.dart';
import '../services/screenplay_scene_queries.dart';
import 'novel_providers.dart'
    show resolvedWorkContentProvider, resolvedWorkOverlayProvider;

part 'screenplay_scene_providers.g.dart';

@riverpod
Future<ScreenplaySceneQueries> screenplaySceneQueries(
  Ref ref,
  WorkRef work,
) async {
  final lease = ref.keepAlive();
  try {
    return LocalScreenplaySceneQueries(
      await ref.watch(resolvedWorkContentProvider(work).future),
    );
  } finally {
    lease.close();
  }
}

@riverpod
Future<ScreenplaySceneCommands> screenplaySceneCommands(
  Ref ref,
  WorkRef work,
) async {
  if (work.source != localSource) {
    throw StateError('workspace.read_only');
  }
  final lease = ref.keepAlive();
  try {
    final (content, overlay) = await (
      ref.watch(resolvedWorkContentProvider(work).future),
      ref.watch(resolvedWorkOverlayProvider(work).future),
    ).wait;
    return LocalScreenplaySceneCommands(content, overlay);
  } finally {
    lease.close();
  }
}

@riverpod
Stream<List<ScreenplaySceneSummary>> screenplayScenes(
  Ref ref,
  WorkRef work,
  String episodeId,
) async* {
  final queries = await ref.watch(screenplaySceneQueriesProvider(work).future);
  yield* queries.watchScenes((work: work, episodeId: episodeId));
}

@riverpod
Stream<Map<String, List<ScreenplaySceneSummary>>> screenplayScenesOfScreenplay(
  Ref ref,
  WorkRef work,
  String screenplayId,
) async* {
  if (work.source != localSource) {
    yield* watchRemoteReading(ref, work, remoteSeriesScenes, {
      'screenplayId': screenplayId,
    });
    return;
  }
  final queries = await ref.watch(screenplaySceneQueriesProvider(work).future);
  yield* queries.watchScenesOfScreenplay((
    work: work,
    screenplayId: screenplayId,
  ));
}

@riverpod
Stream<List<ScreenplayAppearanceMatrixRow>> screenplayAppearanceMatrix(
  Ref ref,
  WorkRef work,
  String episodeId,
) async* {
  final queries = await ref.watch(screenplaySceneQueriesProvider(work).future);
  yield* queries.watchAppearanceMatrix((work: work, episodeId: episodeId));
}

@riverpod
Stream<List<ScreenplayElement>> screenplaySceneElements(
  Ref ref,
  WorkRef work,
  String sceneId,
) async* {
  final queries = await ref.watch(screenplaySceneQueriesProvider(work).future);
  yield* queries.watchElements((work: work, sceneId: sceneId));
}

@riverpod
Stream<List<EpisodeScriptScenePreview>> screenplayEpisodeScriptPreview(
  Ref ref,
  WorkRef work,
  String episodeId,
) async* {
  if (work.source != localSource) {
    yield* watchRemoteReading(ref, work, remoteScript, {
      'episodeId': episodeId,
    });
    return;
  }
  final queries = await ref.watch(screenplaySceneQueriesProvider(work).future);
  yield* queries.watchEpisodeScriptPreview((work: work, episodeId: episodeId));
}

@riverpod
Stream<ScreenplayDocument> screenplayDocument(
  Ref ref,
  EpisodeRef episode,
) async* {
  final queries = await ref.watch(
    screenplaySceneQueriesProvider(episode.work).future,
  );
  yield* queries.watchDocument(episode);
}
