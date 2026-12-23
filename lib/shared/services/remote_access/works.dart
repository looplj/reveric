// 职责: 将远程书架和阅读订阅绑定到当前电脑的作品及内容库。
// 关联文件:
//   lib/shared/services/remote_access/routes.dart
//   lib/shared/services/remote_access/library.dart
//   lib/shared/services/remote_access/reading.dart
//   lib/shared/services/remote_access/work_images.dart
//   lib/shared/services/remote_access/subscriptions.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../entity_graph/providers.dart';
import '../../models/work_ref.dart';
import '../../providers/async_read.dart';
import '../../providers/maps_providers.dart';
import '../../providers/novel_providers.dart';
import '../../providers/relation_providers.dart';
import '../../providers/screenplay_providers.dart';
import '../../providers/work_resume.dart';
import 'library.dart';
import 'reading.dart';
import 'rpc.dart';
import 'subscriptions.dart';
import 'work_images.dart';

void registerWorkRoutes(RemoteRouter router, ProviderContainer container) {
  registerLibraryRoutes(router, container);
  registerWorkImages(router, container);

  void subscribe<T>(
    RemoteMethod<T> method,
    ProviderListenable<AsyncValue<T>> Function(WorkRef, Params) local,
  ) {
    router.stream(
      method,
      (args) =>
          watchProvider(container, local(localWorkRef(args['workId']), args)),
    );
  }

  subscribe(
    remoteChapterResume,
    (work, args) => args['lastWritten'] == true
        ? lastWrittenPreviewProvider(work)
        : chapterResumeProvider(work),
  );
  subscribe(
    remoteScreenplayResume,
    (work, _) => screenplayResumeProvider(work),
  );
  subscribe(remoteChapterTree, (work, _) => chapterTreeProvider(work));
  subscribe(
    remoteChapterBody,
    (work, args) => chapterContentByIdProvider((
      work: work,
      chapterId: args['chapterId'] as String,
    )),
  );
  subscribe(
    remoteChapter,
    (work, args) => chapterByIdProvider((
      work: work,
      chapterId: args['chapterId'] as String,
    )),
  );
  subscribe(remoteProfiles, (work, _) => characterProfilesProvider(work));
  subscribe(remoteOutlines, (work, _) => outlinesProvider(work));
  subscribe(remoteSnapshot, (work, _) => currentStateSnapshotProvider(work));
  subscribe(remoteForeshadowings, (work, _) => foreshadowingsProvider(work));
  subscribe(remoteRelations, (work, _) => allRelationsProvider(work));
  subscribe(
    remoteRelationDetail,
    (work, args) => relationDetailProvider((
      work: work,
      relationId: args['relationId'] as String,
    )),
  );
  subscribe(
    remoteItems,
    (work, args) => itemsProvider((work: work, type: args['type'] as String)),
  );
  subscribe(
    remoteDocuments,
    (work, args) =>
        documentsProvider((work: work, type: args['type'] as String)),
  );
  subscribe(remoteLocations, (work, _) => locationsProvider(work));
  subscribe(remoteMaps, (work, _) => mapsProvider(work));
  subscribe(
    remoteMarkers,
    (work, args) =>
        mapLocationsProvider((work: work, mapId: args['mapId'] as String)),
  );
  subscribe(remoteRoot, (work, _) => screenplayRootProvider(work));
  subscribe(
    remoteSeasons,
    (work, args) => screenplaySeasonsProvider(work, args['screenplayId']),
  );
  subscribe(
    remoteEpisodes,
    (work, args) => screenplayEpisodesProvider(work, args['seasonId']),
  );
  subscribe(
    remoteSeriesEpisodes,
    (work, args) =>
        screenplayEpisodesOfScreenplayProvider(work, args['screenplayId']),
  );
  subscribe(
    remoteSeriesScenes,
    (work, args) =>
        screenplayScenesOfScreenplayProvider(work, args['screenplayId']),
  );
  subscribe(
    remoteCounts,
    (work, args) => screenplayCountsProvider((
      work: work,
      screenplayId: args['screenplayId'] as String,
    )),
  );
  subscribe(
    remoteOverview,
    (work, args) => screenplayOverviewProvider(
      work,
      args['screenplayId'],
      seasonId: args['seasonId'],
    ),
  );
  subscribe(
    remoteScript,
    (work, args) =>
        screenplayEpisodeScriptPreviewProvider(work, args['episodeId']),
  );
  router.handle(remoteSceneDetails, (args) {
    final work = localWorkRef(args['workId'] as String);
    final target = (work: work, sceneId: args['sceneId'] as String);
    return container.withProvider(screenplaySceneQueriesProvider(work).future, (
      future,
    ) async {
      final queries = await future;
      final scene = await queries.getScene(target);
      if (scene == null) {
        return null;
      }
      final cast = await queries.getSceneCharacters(target);
      final names = {
        if (cast.isNotEmpty)
          for (final profile in await container.readFuture(
            characterProfilesProvider(work).future,
          ))
            profile.id: profile.name,
      };
      return (
        episodeId: scene.episodeId,
        cast: [for (final member in cast) names[member.characterId]],
        events: scene.events ?? const <Params>[],
      );
    });
  });
}
