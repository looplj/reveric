// 职责: 验证分集大纲的来源隔离、手动与 Agent 历史、节拍编辑和场次投影。
// 关联文件:
//   lib/shared/providers/screenplay_outline_providers.dart
//   lib/shared/services/screenplay_outline_commands.dart
//   lib/shared/services/screenplay_outline_queries.dart
//   lib/shared/services/screenplay_outline_save.dart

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
import 'package:reveric/shared/services/screenplay_outline_commands.dart';
import 'package:reveric/shared/services/screenplay_outline_queries.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/working_overlay.dart';

import '../../helpers/novel_write_fixture.dart';

void main() {
  final work = localWorkRef('script');
  const remote = (source: (sourceId: 'remote'), workId: 'script');
  late AppDatabase app;
  late NovelContentDatabase db;
  late ProviderContainer container;
  late Completer<List<ScreenplayBeatSummary>> delayed;
  late ScreenplayService service;
  late String screenplayId;
  late String seasonId;
  late EpisodeRef episode;

  setUp(() async {
    app = AppDatabase.forTest(NativeDatabase.memory());
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    delayed = Completer<List<ScreenplayBeatSummary>>();
    await app.novelDao.create(
      id: work.workId,
      title: 'Script',
      description: '',
      contentKind: contentKindScreenplay,
      contentDatabasePath: 'test',
    );
    service = ScreenplayService(db);
    final initial = await service.createInitialStructure();
    screenplayId = (await db.screenplayDao.getRoot())!.id;
    seasonId = initial.seasonId;
    episode = (work: work, episodeId: initial.episodeId);
    container = ProviderContainer.test(
      overrides: [
        appDatabaseProvider.overrideWithValue(app),
        novelContentDatabaseProvider('test').overrideWithValue(db),
        novelWriteServiceProvider.overrideWithValue(
          buildNovelWriteService(app),
        ),
        screenplayOutlineQueriesProvider(
          remote,
        ).overrideWith((ref) async => _DelayedBeats(delayed.future)),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await app.close();
  });

  test('delayed results and writes are isolated for equal IDs', () async {
    final commands = await container
        .read(screenplayOutlineCommandsProvider(work).future)
        .timeout(const Duration(seconds: 5));
    final queries = await container.read(
      screenplayOutlineQueriesProvider(work).future,
    );
    final id = await commands.createBeat(
      episode,
      screenplayId: screenplayId,
      actNumber: 1,
      title: 'Local',
    );
    final localBeats = screenplayBeatsProvider(work, episode.episodeId);
    final remoteBeats = screenplayBeatsProvider(remote, episode.episodeId);
    container.listen(localBeats, (_, _) {});
    container.listen(remoteBeats, (_, _) {});
    final pending = container.read(remoteBeats.future);
    expect((await container.read(localBeats.future)).single.title, 'Local');
    for (final other in [remote, localWorkRef('another')]) {
      final foreign = (work: other, episodeId: episode.episodeId);
      expect(() => queries.watchOutline(foreign), throwsStateError);
      expect(
        () => queries.getBeat((work: other, beatId: id)),
        throwsStateError,
      );
      expect(
        () => commands.saveEpisodeOutline(foreign, 'wrong'),
        throwsStateError,
      );
      expect(
        () => commands.deleteBeat((work: other, beatId: id)),
        throwsStateError,
      );
    }
    final content = await container.read(
      resolvedWorkContentProvider(work).future,
    );
    final overlay = await container.read(
      resolvedWorkOverlayProvider(work).future,
    );
    final mismatched = LocalScreenplayOutlineCommands(
      content,
      overlay.forNovel('another'),
    );
    expect(
      () => mismatched.saveEpisodeOutline(episode, 'wrong'),
      throwsStateError,
    );
    await expectLater(
      container.read(screenplayOutlineCommandsProvider(remote).future),
      throwsStateError,
    );
    delayed.complete([
      ScreenplayBeatSummary(
        id: id,
        episodeId: episode.episodeId,
        actNumber: 1,
        beatNumber: 1,
        title: 'Remote',
        description: '',
        sceneCount: 0,
        pageEighths: 0,
      ),
    ]);
    expect((await pending).single.title, 'Remote');
    expect(container.read(localBeats).requireValue.single.title, 'Local');
    expect(
      (await db.screenplayDao.getEpisode(episode.episodeId))!.outline,
      isEmpty,
    );
  });

  test(
    'manual and Agent changes update the same episode and directory',
    () async {
      final commands = await container.read(
        screenplayOutlineCommandsProvider(work).future,
      );
      final directory = screenplayEpisodesProvider(work, seasonId);
      final detail = screenplayEpisodeProvider(work, episode.episodeId);
      final listed = Completer<void>();
      final shown = Completer<void>();
      container.listen(directory, (_, value) {
        if (!listed.isCompleted && value.value?.single.outline == 'Manual') {
          listed.complete();
        }
      });
      container.listen(detail, (_, value) {
        if (!shown.isCompleted && value.value?.outline == 'Manual') {
          shown.complete();
        }
      });
      expect((await container.read(directory.future)).single.outline, isEmpty);
      expect((await container.read(detail.future))!.outline, isEmpty);
      Future<WorkingChange> stage(String text) => commands.stageEpisodeOutline(
        episode,
        expectedText: '',
        outline: text,
        sessionId: 'session',
        turnId: 'turn',
        toolName: 'Write',
      );
      final change = await stage('Agent');
      await expectLater(
        stage('Stale'),
        throwsA(isA<WorkingOverlayConflictException>()),
      );
      expect(await commands.saveEpisodeOutline(episode, 'Manual'), isTrue);
      await (
        listed.future,
        shown.future,
      ).wait.timeout(const Duration(seconds: 5));
      expect(
        (await db.workingChangeDao.getById(change.id))!.status,
        workingChangeStatusCommitted,
      );
      expect(await commands.saveEpisodeOutline(episode, 'Manual'), isFalse);
      final overlay = await container.read(
        resolvedWorkOverlayProvider(work).future,
      );
      final items = await overlay.getChangeCommitItemsForResource(
        '/episodes/${episode.episodeId}/outline',
      );
      expect(
        items.map((item) => item.newText),
        unorderedEquals(['Agent', 'Manual']),
      );
    },
  );

  test(
    'beat patches preserve concurrent fields and keep scene summaries in sync',
    () async {
      final commands = await container.read(
        screenplayOutlineCommandsProvider(work).future,
      );
      final queries = await container.read(
        screenplayOutlineQueriesProvider(work).future,
      );
      Future<String> create(EpisodeRef target) =>
          commands.createBeat(target, screenplayId: screenplayId, actNumber: 1);
      final first = (work: work, beatId: await create(episode));
      final second = (work: work, beatId: await create(episode));
      final other = await service.createEpisode(seasonId: seasonId);
      final foreign = await create((work: work, episodeId: other));
      await service.createScene(
        screenplayId: screenplayId,
        episodeId: episode.episodeId,
        beatId: first.beatId,
        synopsis: 'Encounter',
      );
      final entries = screenplayOutlineProvider(work, episode.episodeId);
      final renamed = Completer<void>();
      container.listen(entries, (_, value) {
        if (!renamed.isCompleted &&
            value.value?.single.beatTitle == 'Conflict') {
          renamed.complete();
        }
      });
      expect(
        (await container.read(entries.future)).single.scene.synopsis,
        'Encounter',
      );
      await Future.wait([
        commands.updateBeat(first, title: const Optional.present('Conflict')),
        commands.updateBeat(
          first,
          description: const Optional.present('First meeting'),
        ),
      ]);
      await renamed.future.timeout(const Duration(seconds: 5));
      final beat = (await queries.getBeat(first))!;
      expect((beat.title, beat.description), ('Conflict', 'First meeting'));
      await expectLater(
        commands.moveBeatBefore(first, foreign),
        throwsA(isA<ScreenplayServiceException>()),
      );
      await commands.moveBeatAfter(first, second.beatId);
      final ordered = await queries.watchBeats(episode).first;
      expect(ordered.map((beat) => beat.id), [second.beatId, first.beatId]);
      expect(ordered.last.sceneCount, 1);
      await commands.moveBeatToActEnd(first, 2);
      expect((await queries.getBeat(first))!.actNumber, 2);
      await commands.deleteBeat(first);
      expect(await queries.getBeat(first), isNull);
      expect(
        (await queries.watchOutline(episode).first).single.beatTitle,
        isNull,
      );
      expect(
        (await queries.watchBeats(episode).first).single.id,
        second.beatId,
      );
    },
  );
}

class _DelayedBeats implements ScreenplayOutlineQueries {
  _DelayedBeats(this.beats);

  final Future<List<ScreenplayBeatSummary>> beats;

  @override
  Stream<List<ScreenplayBeatSummary>> watchBeats(EpisodeRef target) =>
      beats.asStream();

  @override
  Future<ScreenplayBeatRow?> getBeat(BeatRef target) =>
      throw UnimplementedError();

  @override
  Stream<List<ScreenplayOutlineEntry>> watchOutline(EpisodeRef target) =>
      throw UnimplementedError();
}
