// 职责: 验证剧本场次按作品隔离、分集正文和出场统计同步、延迟回流及冲突草稿。
// 关联文件:
//   lib/shared/providers/screenplay_scene_providers.dart
//   lib/shared/services/screenplay_scene_queries.dart
//   lib/shared/services/screenplay_scene_commands.dart
//   lib/shared/widgets/screenplay/document_session.dart

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/models/screenplay.dart';
import 'package:reveric/shared/models/screenplay_document.dart';
import 'package:reveric/shared/models/screenplay_element.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/screenplay_providers.dart';
import 'package:reveric/shared/services/screenplay_scene_commands.dart';
import 'package:reveric/shared/services/screenplay_scene_queries.dart';
import 'package:reveric/shared/services/working_overlay.dart';
import 'package:reveric/shared/widgets/screenplay/document_session.dart';

import '../../helpers/novel_write_fixture.dart';

void main() {
  final work = localWorkRef('screenplay');
  const remote = (source: (sourceId: 'remote'), workId: 'screenplay');
  late AppDatabase app;
  late NovelContentDatabase db;
  late ProviderContainer container;
  late Completer<ScreenplayDocument> delayed;
  late EpisodeRef episode;
  late String screenplayId;
  late ScreenplaySceneCommands commands;
  late ScreenplaySceneQueries queries;

  setUp(() async {
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    app = AppDatabase.forTest(NativeDatabase.memory());
    delayed = Completer<ScreenplayDocument>();
    await app.novelDao.create(
      id: work.workId,
      contentKind: contentKindScreenplay,
      title: '剧本',
      description: '',
      contentDatabasePath: 'test',
    );
    container = ProviderContainer.test(
      overrides: [
        appDatabaseProvider.overrideWithValue(app),
        novelContentDatabaseProvider('test').overrideWithValue(db),
        novelWriteServiceProvider.overrideWithValue(
          buildNovelWriteService(app),
        ),
        screenplaySceneQueriesProvider(
          remote,
        ).overrideWith((ref) async => _DelayedScenes(delayed.future)),
      ],
    );
    final structure = await container.read(
      screenplayCommandsProvider(work).future,
    );
    final initial = await structure.createInitialStructure(work);
    episode = (work: work, episodeId: initial.episodeId);
    screenplayId = (await db.screenplayDao.getRoot())!.id;
    commands = await container
        .read(screenplaySceneCommandsProvider(work).future)
        .timeout(const Duration(seconds: 5));
    queries = await container.read(screenplaySceneQueriesProvider(work).future);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await app.close();
  });

  Future<SceneRef> createScene(String title) async => (
    work: work,
    sceneId: await commands.createScene(
      episode,
      screenplayId: screenplayId,
      title: title,
      interiorExterior: screenplayInterior,
    ),
  );

  test(
    'late equal-ID documents stay with their source and commands reject foreign references',
    () async {
      final scene = await createScene('本机');
      final local = screenplayDocumentProvider(episode);
      final other = screenplayDocumentProvider((
        work: remote,
        episodeId: episode.episodeId,
      ));
      container.listen(local, (_, _) {});
      container.listen(other, (_, _) {});
      final incoming = container.read(other.future);
      final original = await container.read(local.future);
      final updated = Completer<void>();
      container.listen(local, (_, next) {
        if (!updated.isCompleted &&
            next.value?.scenes[scene.sceneId]?.title == '新标题') {
          updated.complete();
        }
      });
      await commands.updateScene(scene, title: const Optional.present('新标题'));
      await updated.future.timeout(const Duration(seconds: 5));
      delayed.complete(original);
      expect((await incoming).scenes[scene.sceneId]!.title, '本机');
      expect(
        container.read(local).requireValue.scenes[scene.sceneId]!.title,
        '新标题',
      );
      for (final owner in [remote, localWorkRef('another')]) {
        final target = (work: owner, sceneId: scene.sceneId);
        expect(() => queries.getScene(target), throwsStateError);
        expect(() => commands.deleteScene(target), throwsStateError);
        expect(
          () => commands.writeElements(target, elements: const []),
          throwsStateError,
        );
      }
      await expectLater(
        container.read(screenplaySceneCommandsProvider(remote).future),
        throwsStateError,
      );
      expect((await queries.getScene(scene))!.title, '新标题');
    },
  );

  test(
    'a cross-episode move updates the document, headings, scene list and appearance matrix',
    () async {
      final moving = await createScene('起航');
      final stationary = await createScene('码头');
      final content = await container.read(
        resolvedWorkContentProvider(work).future,
      );
      final character = await content.createCharacterProfile(name: '苏遥');
      await db
          .into(db.locations)
          .insert(LocationsCompanion.insert(id: 'pier', name: '码头'));
      await commands.updateScene(
        moving,
        locationId: const Optional.present('pier'),
      );
      await commands.writeElements(
        moving,
        elements: [
          ScreenplayElement(
            type: ScreenplayElementType.character,
            characterId: character,
          ),
          const ScreenplayElement(
            type: ScreenplayElementType.dialogue,
            text: '走吧。',
          ),
        ],
      );
      final structure = await container.read(
        screenplayCommandsProvider(work).future,
      );
      final first = (await db.screenplayDao.getEpisode(episode.episodeId))!;
      final next = (
        work: work,
        episodeId: await structure.createEpisode((
          work: work,
          seasonId: first.seasonId,
        )),
      );
      final appearances = screenplayAppearanceMatrixProvider(
        work,
        next.episodeId,
      );
      final appeared = Completer<ScreenplayAppearanceMatrixRow>();
      container.listen(appearances, (_, value) {
        final rows = value.asData?.value;
        if (!appeared.isCompleted && rows != null && rows.isNotEmpty) {
          appeared.complete(rows.single);
        }
      });
      expect(await container.read(appearances.future), isEmpty);
      await commands.moveSceneToEpisodeEnd(moving, next.episodeId);
      final row = await appeared.future.timeout(const Duration(seconds: 5));
      expect((row.sceneId, row.sceneNumber), (moving.sceneId, 1));
      expect(row.characterIds, [character]);
      for (final references in [
        await queries.getCharacterSceneReferences(work, character),
        await queries.getLocationSceneReferences(work, 'pier'),
      ]) {
        final reference = references.single;
        expect(reference.sceneId, moving.sceneId);
        expect((reference.episodeNumber, reference.sceneNumber), (2, 1));
      }
      expect((await queries.readDocument(episode)).sceneOrder, [
        stationary.sceneId,
      ]);
      expect(
        (await queries.watchScenes(episode).first).single.id,
        stationary.sceneId,
      );
      final moved = await queries.readDocument(next);
      expect(moved.sceneOrder, [moving.sceneId]);
      expect(moved.elements.last.text, '走吧。');
      expect(
        moved.elements.every((element) => element.episodeId == next.episodeId),
        isTrue,
      );
      expect((await queries.getScene(moving))!.row.dialogueLineCount, 1);
      expect(
        (await queries.watchEpisodeScriptPreview(next).first).single.scene.id,
        moving.sceneId,
      );
      expect(await queries.getSceneNumber(stationary), 1);
      expect(
        () => commands.saveDocument(episode, baseline: moved, target: moved),
        throwsStateError,
      );
      await commands.deleteScene(moving);
      expect((await queries.readDocument(next)).scenes, isEmpty);
      expect(await queries.watchAppearanceMatrix(next).first, isEmpty);
    },
  );

  test(
    'partial writes preserve other fields, conflicts retain the document draft until reload',
    () async {
      final scene = await createScene('初稿');
      await commands.writeElements(
        scene,
        elements: const [
          ScreenplayElement(type: ScreenplayElementType.action, text: '原文'),
        ],
      );
      await Future.wait([
        commands.updateScene(scene, synopsis: const Optional.present('新梗概')),
        commands.updateScene(
          scene,
          interiorExterior: const Optional.present(null),
        ),
      ]);
      final record = (await queries.getScene(scene))!;
      expect(
        (record.title, record.synopsis, record.interiorExterior),
        ('初稿', '新梗概', null),
      );
      final baseline = await queries.readDocument(episode);
      final session = ScreenplayDocumentSession.forEpisode(
        container,
        episode,
        baseline,
      );
      addTearDown(session.dispose);
      session.controller.edit([
        for (final e in baseline.elements)
          e.isHeading ? e : e.copyWith(text: '本地草稿'),
      ]);
      await commands.stageSceneChange(
        scene,
        field: 'title',
        expectedText: '初稿',
        text: '外部标题',
        sessionId: 'session',
        turnId: 'turn',
        toolName: 'Edit',
      );
      await expectLater(
        commands.stageSceneChange(
          scene,
          field: 'title',
          expectedText: '初稿',
          text: '过期标题',
          sessionId: 'session',
          turnId: 'turn',
          toolName: 'Edit',
        ),
        throwsA(isA<WorkingOverlayConflictException>()),
      );
      session.acceptExternal(await queries.readDocument(episode));
      await expectLater(
        session.flush(),
        throwsA(
          isA<ScreenplayServiceException>().having(
            (e) => e.errorCode,
            'code',
            'stale_screenplay_edit',
          ),
        ),
      );
      expect(session.controller.screenplay!.elements.last.text, '本地草稿');
      expect(session.queue.isDirty, isTrue);
      expect((await queries.getScene(scene))!.title, '外部标题');
      await session.reload();
      expect(session.controller.screenplay!.elements.last.text, '原文');
      expect(
        session.controller.screenplay!.scenes[scene.sceneId]!.title,
        '外部标题',
      );
      expect(session.queue.isDirty, isFalse);
    },
  );
}

final class _DelayedScenes implements ScreenplaySceneQueries {
  const _DelayedScenes(this.delayed);
  final Future<ScreenplayDocument> delayed;
  @override
  Stream<ScreenplayDocument> watchDocument(EpisodeRef target) =>
      delayed.asStream();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
