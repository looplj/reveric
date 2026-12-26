// 职责: 验证分镜与制作片段在跨来源、跨场次和交错写入时保持归属与订阅一致。
// 关联文件:
//   lib/shared/providers/storyboard.dart
//   lib/shared/services/storyboard/queries.dart
//   lib/shared/services/storyboard/commands.dart
//   lib/shared/services/storyboard/edit_orchestrator.dart

import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/models/production/style.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/storyboard.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/commands.dart';
import 'package:reveric/shared/services/storyboard/edit_orchestrator.dart';
import 'package:reveric/shared/services/storyboard/queries.dart';
import 'package:reveric/shared/services/storyboard/service.dart';

import '../../helpers/novel_write_fixture.dart';

void main() {
  final work = localWorkRef('series');
  final another = localWorkRef('another');
  const remote = (source: (sourceId: 'remote'), workId: 'series');
  late AppDatabase app;
  late NovelContentDatabase db;
  late ProviderContainer container;
  late StoryboardQueries queries;
  late StoryboardCommands commands;
  late ScreenplayService screenplay;
  late SceneRef scene;
  late EpisodeRef episode;
  late String rootId;
  late Completer<ProductionClipRow> delayed;

  ProductionClipRef clip(String id) => (work: work, clipId: id);

  setUp(() async {
    app = AppDatabase.forTest(NativeDatabase.memory());
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    delayed = Completer<ProductionClipRow>();
    for (final owner in [work, another]) {
      await app.novelDao.create(
        id: owner.workId,
        title: owner.workId,
        description: '',
        contentKind: contentKindScreenplay,
        contentDatabasePath: 'shared',
      );
    }
    screenplay = ScreenplayService(db, novelId: work.workId);
    final initial = await screenplay.createInitialStructure();
    rootId = (await db.screenplayDao.getRoot())!.id;
    episode = (work: work, episodeId: initial.episodeId);
    scene = (
      work: work,
      sceneId: await screenplay.createScene(
        screenplayId: rootId,
        episodeId: episode.episodeId,
      ),
    );
    container = ProviderContainer.test(
      overrides: [
        appDatabaseProvider.overrideWithValue(app),
        novelContentDatabaseProvider('shared').overrideWithValue(db),
        novelWriteServiceProvider.overrideWithValue(
          buildNovelWriteService(app),
        ),
        storyboardQueriesProvider(
          remote,
        ).overrideWith((ref) async => _DelayedClips(delayed.future)),
      ],
    );
    // 纯 read 发起命令时也能完成内容库和历史的装配。
    commands = await container
        .read(storyboardCommandsProvider(work).future)
        .timeout(const Duration(seconds: 5));
    queries = await container.read(storyboardQueriesProvider(work).future);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await app.close();
  });

  test(
    'work identity and late results stay isolated for the same clip ID',
    () async {
      final row = await commands.create(work, scene: scene);
      final target = clip(row.id);
      final localValue = productionClipProvider(target);
      final remoteValue = productionClipProvider((
        work: remote,
        clipId: row.id,
      ));
      container.listen(remoteValue, (_, _) {});
      final pending = container.read(remoteValue.future);
      container.listen(localValue, (_, _) {});
      expect((await container.read(localValue.future))?.id, row.id);
      for (final owner in [another, remote]) {
        final wrong = (work: owner, clipId: row.id);
        final wrongScene = (work: owner, sceneId: scene.sceneId);
        expect(() => queries.getClip(wrong), throwsStateError);
        expect(
          () => queries.watchShots((work: owner, episodeId: episode.episodeId)),
          throwsStateError,
        );
        expect(
          () => commands.create(work, scene: wrongScene),
          throwsStateError,
        );
        expect(() => commands.copy(target, wrongScene), throwsStateError);
        expect(() => commands.reorder(scene, [wrong]), throwsStateError);
        expect(() => commands.delete(wrong), throwsStateError);
        expect(
          () => commands.update(
            target,
            scene: Optional.present(wrongScene),
            changes: const ClipChanges(),
          ),
          throwsStateError,
        );
      }
      await expectLater(
        container.read(storyboardCommandsProvider(remote).future),
        throwsStateError,
      );
      final updated = Completer<void>();
      container.listen(localValue, (_, next) {
        if (next.value?.title == 'local' && !updated.isCompleted) {
          updated.complete();
        }
      });
      await commands.update(
        target,
        changes: const ClipChanges(title: Optional.present('local')),
      );
      await updated.future.timeout(const Duration(seconds: 5));
      delayed.complete(row.copyWith(title: 'remote'));
      expect((await pending)?.title, 'remote');
      expect((await container.read(localValue.future))?.title, 'local');
    },
  );

  test(
    'canvas and storyboard edits preserve unrelated fields and copy current data',
    () async {
      final row = await commands.create(
        work,
        scene: scene,
        changes: const ClipChanges(durationMs: Optional.present(2000)),
      );
      final target = clip(row.id);
      final service = StoryboardService(db);
      final newTitle = await commands.update(
        target,
        changes: const ClipChanges(title: Optional.present('new')),
      );
      expect(newTitle.durationMs, 2000);
      await service.apply(row.id, {
        ...service.snapshot(newTitle),
        'prompt': 'canvas',
      });
      await commands.update(
        target,
        changes: const ClipChanges(durationMs: Optional.present(null)),
      );
      final copy = await commands.copy(target, scene);
      expect(
        (copy.title, copy.prompt, copy.durationMs),
        ('new', 'canvas', null),
      );
      final order = [clip(copy.id), target];
      await commands.reorder(scene, order);
      expect(
        (await queries.watchShots(episode).first).map((r) => r.id),
        order.map((r) => r.clipId),
      );
      expect((await service.getShot(row.id))!.prompt, 'canvas');
      await commands.delete(clip(copy.id));
      expect(await queries.getClip(clip(copy.id)), isNull);
      await expectLater(
        commands.reorder(scene, order),
        throwsA(isA<StoryboardException>()),
      );
      expect((await queries.sceneShots(scene)).single.id, row.id);
    },
  );

  test(
    'moving a free clip validates the episode and keeps its original node',
    () async {
      final row = await commands.create(work, episode: episode);
      final target = clip(row.id);
      final node = await StoryboardService(db).ensureClipNode(row.id);
      expect(await queries.watchShots(episode).first, isEmpty);
      expect((await queries.episodeClips(episode)).single.id, row.id);
      final next = await screenplay.createSeason(screenplayId: rootId);
      final destination = (
        work: work,
        sceneId: await screenplay.createScene(
          screenplayId: rootId,
          episodeId: next.episodeId,
        ),
      );
      await expectLater(
        commands.create(work, scene: destination, episode: episode),
        throwsA(isA<StoryboardException>()),
      );
      await expectLater(
        commands.update(
          target,
          scene: Optional.present(destination),
          changes: const ClipChanges(),
        ),
        throwsA(isA<StoryboardException>()),
      );
      await expectLater(
        queries.sceneShots(scene, episodeId: next.episodeId),
        throwsA(isA<StoryboardException>()),
      );
      expect((await queries.getClip(target))?.sceneId, isNull);
      await commands.update(
        target,
        scene: Optional.present(scene),
        changes: const ClipChanges(),
      );
      expect((await queries.watchShots(episode).first).single.id, row.id);
      expect((await StoryboardService(db).ensureClipNode(row.id)).id, node.id);
    },
  );

  test('default and per-clip style selections are bound to the work', () async {
    final canvas = ProductionCanvasService(
      StoryboardService(db),
      MediaLibraryService(
        app,
        MediaService(FfmpegRunner()),
        Directory.systemTemp,
      ),
      work.workId,
    );
    final row = await commands.create(work, scene: scene);
    final style = PresetProductionStyle('pixel-art');
    for (final owner in [another, remote]) {
      expect(
        () => canvas.styleQueries.requireStyle(owner, style.stored),
        throwsStateError,
      );
      expect(
        () => canvas.styleCommands.setDefault(owner, style),
        throwsStateError,
      );
      expect(
        () =>
            canvas.styleCommands.setClip((work: owner, clipId: row.id), style),
        throwsStateError,
      );
    }
    expect(
      () => canvas.styleQueries.watchStyles(remote.source),
      throwsStateError,
    );
    await canvas.styleCommands.setDefault(work, style);
    await canvas.styleCommands.setClip(clip(row.id), const NoProductionStyle());
    expect((await queries.watchSettings(work).first)?.styleId, style.stored);
    expect((await queries.getClip(clip(row.id)))?.styleSelection, 'none');
    await canvas.styleCommands.setClip(
      clip(row.id),
      const InheritedProductionStyle(),
    );
    expect((await queries.getClip(clip(row.id)))?.styleSelection, isNull);
    await canvas.styleCommands.setDefault(work, const NoProductionStyle());
    expect((await queries.watchSettings(work).first)?.styleId, isNull);
  });

  test(
    'agent input saves use the same scene order and roll back invalid moves',
    () async {
      final first = await commands.create(work, scene: scene);
      final second = await commands.create(
        work,
        scene: scene,
        changes: const ClipChanges(prompt: Optional.present('unchanged')),
      );
      final canvas = ProductionCanvasService(
        StoryboardService(db),
        MediaLibraryService(
          app,
          MediaService(FfmpegRunner()),
          Directory.systemTemp,
        ),
        work.workId,
      );
      final node = await canvas.shots.ensureClipNode(second.id);
      final overlay = await container.read(
        resolvedWorkOverlayProvider(work).future,
      );
      Future<void> save(int index) => canvas.saveDraft(
        nodeId: node.id,
        values: {'sort_order': index},
        inputs: const [],
        overlay: overlay,
        origin: const ShotEditOrigin.agent(sessionId: 'session', tool: 'Write'),
      );
      await save(0);
      await expectLater(save(9), throwsA(isA<StoryboardException>()));
      final rows = await queries.sceneShots(scene);
      expect(
        [for (final row in rows) (row.id, row.sortOrder)],
        [(second.id, 0), (first.id, 1)],
      );
      expect(rows.first.prompt, 'unchanged');
    },
  );
}

final class _DelayedClips implements StoryboardQueries {
  const _DelayedClips(this.pending);
  final Future<ProductionClipRow> pending;

  @override
  Stream<ProductionClipRow?> watchClip(ProductionClipRef target) =>
      Stream.fromFuture(pending);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError(invocation.memberName.toString());
}
