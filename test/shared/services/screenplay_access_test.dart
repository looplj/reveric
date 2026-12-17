// 职责: 验证剧本根设置、季集目录和工作区定位在并发编辑和切换来源时的一致性。
// 关联文件:
//   lib/shared/services/screenplay_queries.dart
//   lib/shared/services/screenplay_commands.dart
//   lib/shared/providers/screenplay_providers.dart
//   lib/shared/database/novel_content_daos/screenplay_dao.dart

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/models/screenplay.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/screenplay_providers.dart';
import 'package:reveric/shared/services/screenplay_commands.dart';
import 'package:reveric/shared/services/screenplay_queries.dart';

import '../../helpers/novel_write_fixture.dart';

void main() {
  final work = localWorkRef('series');
  final another = localWorkRef('another');
  const remote = (source: (sourceId: 'remote'), workId: 'series');
  late AppDatabase app;
  late NovelContentDatabase db;
  late ProviderContainer container;
  late ScreenplayQueries queries;
  late ScreenplayCommands commands;
  late CreatedSeason initial;
  late ScreenplayRef root;
  late Completer<ScreenplayEpisodeRow> delayed;

  setUp(() async {
    app = AppDatabase.forTest(NativeDatabase.memory());
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    delayed = Completer<ScreenplayEpisodeRow>();
    for (final owner in [work, another]) {
      await app.novelDao.create(
        id: owner.workId,
        title: owner.workId,
        description: '',
        contentKind: contentKindScreenplay,
        contentDatabasePath: 'shared',
      );
    }
    container = ProviderContainer.test(
      overrides: [
        appDatabaseProvider.overrideWithValue(app),
        novelContentDatabaseProvider('shared').overrideWithValue(db),
        novelWriteServiceProvider.overrideWithValue(
          buildNovelWriteService(app),
        ),
        screenplayQueriesProvider(
          remote,
        ).overrideWith((ref) async => _DelayedQueries(delayed.future)),
      ],
    );
    commands = await container
        .read(screenplayCommandsProvider(work).future)
        .timeout(const Duration(seconds: 5));
    initial = await commands.createInitialStructure(
      work,
      plannedEpisodeCount: 8,
    );
    queries = await container.read(screenplayQueriesProvider(work).future);
    root = (work: work, screenplayId: (await queries.getRoot(work))!.id);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await app.close();
  });

  test(
    'late same-ID results and shared paths do not change command ownership',
    () async {
      final episode = (work: work, episodeId: initial.episodeId);
      final localValue = screenplayEpisodeProvider(work, episode.episodeId);
      final remoteValue = screenplayEpisodeProvider(remote, episode.episodeId);
      container.listen(remoteValue, (_, _) {});
      final pending = container.read(remoteValue.future);
      final update = Completer<void>();
      container.listen(localValue, (_, value) {
        if (!update.isCompleted && value.value?.title == 'local') {
          update.complete();
        }
      });
      final original = (await container.read(localValue.future))!;
      for (final owner in [remote, another]) {
        final other = (work: owner, episodeId: episode.episodeId);
        expect(() => queries.getEpisode(other), throwsStateError);
        expect(() => queries.getWorkspaceIndex(owner), throwsStateError);
        expect(() => commands.deleteEpisode(other), throwsStateError);
        expect(
          () => commands.updateEpisode(
            other,
            title: const Optional.present('bad'),
          ),
          throwsStateError,
        );
        expect(
          () => commands.updateSettings(
            owner,
            ratio: const Optional.present('4:3'),
          ),
          throwsStateError,
        );
        expect(
          () => commands.createSeason((
            work: owner,
            screenplayId: root.screenplayId,
          )),
          throwsStateError,
        );
      }
      await expectLater(
        container.read(screenplayCommandsProvider(remote).future),
        throwsStateError,
      );
      await commands.updateEpisode(
        episode,
        title: const Optional.present('local'),
      );
      await update.future.timeout(const Duration(seconds: 5));
      delayed.complete(original.copyWith(title: 'remote'));
      expect((await pending)!.title, 'remote');
      expect((await container.read(localValue.future))!.title, 'local');
    },
  );

  test(
    'partial root and season changes preserve other fields and allow clearing',
    () async {
      final season = (work: work, seasonId: initial.seasonId);
      await Future.wait([
        commands.updateSettings(work, ratio: const Optional.present('4:3')),
        commands.updateSettings(
          work,
          resolution: const Optional.present('1080p'),
        ),
      ]);
      await expectLater(
        commands.updateSettings(
          work,
          resolution: const Optional.present('bad'),
        ),
        throwsFormatException,
      );
      final settings = (await queries.getRoot(work))!;
      expect((settings.ratio, settings.resolution), ('4:3', '1080p'));
      await commands.updateSeason(
        season,
        title: const Optional.present('  第一季  '),
      );
      expect((await queries.getSeason(season))!.plannedEpisodeCount, 8);
      await commands.updateSeason(
        season,
        plannedEpisodeCount: const Optional.present(null),
      );
      final row = (await queries.getSeason(season))!;
      expect((row.title, row.plannedEpisodeCount), ('第一季', null));
    },
  );

  test(
    'single and multi-season changes keep episode order, counts and scene ownership',
    () async {
      final source = (work: work, seasonId: initial.seasonId);
      final episode = (work: work, episodeId: initial.episodeId);
      final counts = screenplayCountsProvider(root);
      final observed = Completer<void>();
      container.listen(counts, (_, next) {
        if (!observed.isCompleted &&
            next.value == (seasonCount: 2, episodeCount: 3)) {
          observed.complete();
        }
      });
      expect(await container.read(counts.future), (
        seasonCount: 1,
        episodeCount: 1,
      ));
      final extra = await commands.createEpisode(source);
      final created = await commands.createSeason(root);
      final destination = (work: work, seasonId: created.seasonId);
      await observed.future.timeout(const Duration(seconds: 5));
      await commands.moveSeason(destination, 1);
      await commands.updateEpisode(
        episode,
        episodeNumber: const Optional.present(2),
      );
      expect((await queries.getEpisodes(source)).map((row) => row.id), [
        extra,
        episode.episodeId,
      ]);
      final service = await container.read(
        resolvedScreenplayServiceProvider(work).future,
      );
      Future<String> addScene() => service.createScene(
        screenplayId: root.screenplayId,
        episodeId: episode.episodeId,
      );
      final first = await addScene();
      final next = await addScene();
      await service.moveSceneBefore(next, first);
      await commands.updateEpisode(
        episode,
        episodeNumber: const Optional.present(1),
        targetSeasonId: Optional.present(destination.seasonId),
      );
      await commands.updateEpisode(
        episode,
        title: const Optional.present('新标题'),
      );
      expect(
        (await queries.getEpisodes(
          destination,
        )).map((row) => (row.id, row.episodeNumber)),
        [(episode.episodeId, 1), (created.episodeId, 2)],
      );
      final index = await queries.getWorkspaceIndex(work);
      expect(index.seasonIds, [created.seasonId, initial.seasonId]);
      expect(index.episodeIdsBySeason, {
        created.seasonId: [episode.episodeId, created.episodeId],
        initial.seasonId: [extra],
      });
      expect(index.sceneIdsByEpisode, {
        episode.episodeId: [next, first],
        created.episodeId: [],
        extra: [],
      });
      expect(await queries.getSceneLocation(work, next), (
        seasonId: created.seasonId,
        episodeId: episode.episodeId,
      ));
      expect(
        (await queries.getOverview(
          root,
          seasonId: created.seasonId,
        )).sceneCount,
        2,
      );
      expect(
        (await queries.getOverview(
          root,
          seasonId: initial.seasonId,
        )).sceneCount,
        0,
      );
      await expectLater(
        commands.deleteEpisode((work: work, episodeId: extra)),
        throwsA(isA<ScreenplayServiceException>()),
      );
      await commands.deleteSeason(destination);
      expect(await queries.getCounts(root), (seasonCount: 1, episodeCount: 1));
      expect((await queries.getWorkspaceIndex(work)).seasonIds, [
        source.seasonId,
      ]);
      expect((await queries.getSeason(source))!.seasonNumber, 1);
      expect(await queries.getSceneLocation(work, next), isNull);
      expect(await queries.getEpisode(episode), isNull);
      await expectLater(
        commands.deleteSeason(source),
        throwsA(isA<ScreenplayServiceException>()),
      );
    },
  );
}

final class _DelayedQueries implements ScreenplayQueries {
  const _DelayedQueries(this.value);
  final Future<ScreenplayEpisodeRow> value;

  @override
  Stream<ScreenplayEpisodeRow?> watchEpisode(EpisodeRef target) =>
      Stream.fromFuture(value);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError(invocation.memberName.toString());
}
