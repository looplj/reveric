// 职责: 验证关系的跨来源隔离、双端及图谱同步、章节与场次证据失效。
// 关联文件:
//   lib/shared/providers/relation_providers.dart
//   lib/shared/services/relation_commands.dart
//   lib/shared/services/relation_queries.dart
//   lib/shared/entity_graph/providers.dart
//   lib/shared/widgets/relation/providers.dart

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/entity_graph/providers.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/relation_providers.dart';
import 'package:reveric/shared/providers/remote_access_providers.dart';
import 'package:reveric/shared/providers/screenplay_providers.dart';
import 'package:reveric/shared/services/remote_access/rpc.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/relation_commands.dart';
import 'package:reveric/shared/services/relation_queries.dart';
import 'package:reveric/shared/widgets/relation/providers.dart';

void main() {
  final work = localWorkRef('work');
  const remote = (source: (sourceId: 'remote'), workId: 'work');
  const timeout = Duration(seconds: 5);
  late NovelContentDatabase db;
  late NovelContentService content;
  late ProviderContainer container;
  late RelationCommands commands;
  late RelationQueries queries;
  late Completer<EntityRelation?> delayed;
  late String source;
  late String target;

  setUp(() async {
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    content = NovelContentService(db, novelId: work.workId);
    delayed = Completer<EntityRelation?>();
    container = ProviderContainer.test(
      overrides: [
        resolvedWorkContentProvider(work).overrideWith((ref) async => content),
        remoteClientProvider(
          remote.source,
        ).overrideWithValue(_DelayedClient(delayed.future)),
      ],
    );
    source = await content.createCharacterProfile(name: 'Aster');
    target = await content.createCharacterProfile(name: 'Briar');
    commands = await container.read(relationCommandsProvider(work).future);
    queries = await container.read(relationQueriesProvider(work).future);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<RelationRef> create({String? chapterId}) async => (
    work: work,
    relationId: await commands.createRelation(
      work,
      sourceType: 'character',
      sourceId: source,
      targetType: 'character',
      targetId: target,
      relationType: 'friend',
      proof: 'local',
      chapterId: chapterId,
    ),
  );

  test('a late source cannot replace or mutate a same-ID relation', () async {
    final relation = await create();
    final detail = relationDetailProvider(relation);
    final other = relationDetailProvider((
      work: remote,
      relationId: relation.relationId,
    ));
    container.listen(other, (_, _) {});
    final pending = container.read(other.future);
    container.listen(detail, (_, _) {});
    final local = (await container.read(detail.future))!;
    delayed.complete(local.copyWith(proof: 'remote'));
    expect((await pending)!.proof, 'remote');
    expect((await container.read(detail.future))!.proof, 'local');

    for (final owner in [remote, localWorkRef('different')]) {
      final foreign = (work: owner, relationId: relation.relationId);
      expect(() => queries.getRelationById(foreign), throwsStateError);
      expect(() => queries.watchAllRelations(owner), throwsStateError);
      expect(
        () =>
            commands.recordChange(foreign, proof: 'foreign', reason: 'change'),
        throwsStateError,
      );
      expect(() => commands.deleteRelation(foreign), throwsStateError);
    }
    await expectLater(
      container.read(relationCommandsProvider(remote).future),
      throwsStateError,
    );
    expect((await queries.getRelationById(relation))!.proof, 'local');
  });

  test('both endpoints and graph observe changes, undo and deletion', () async {
    final relation = await create();
    final graph = allRelationsProvider(work);
    final left = entityRelationsProvider(
      work: work,
      entityType: 'character',
      entityId: source,
    );
    final right = entityRelationsProvider(
      work: work,
      entityType: 'character',
      entityId: target,
    );
    final streams = [graph, left, right];
    final ended = [for (final _ in streams) Completer<void>()];
    final restored = [for (final _ in streams) Completer<void>()];
    final deleted = [for (final _ in streams) Completer<void>()];
    for (final (index, provider) in streams.indexed) {
      container.listen(provider, (_, next) {
        final rows = next.asData?.value;
        if (rows == null) {
          return;
        }
        final event = rows.isEmpty
            ? deleted[index]
            : rows.single.status == 'ended'
            ? ended[index]
            : ended[index].isCompleted
            ? restored[index]
            : null;
        if (event != null && !event.isCompleted) {
          event.complete();
        }
      });
    }
    for (final initial in [graph.future, left.future, right.future]) {
      expect((await container.read(initial)).single.id, relation.relationId);
    }
    final change = await commands.recordChange(
      relation,
      status: const Optional.present('ended'),
      proof: 'goodbye',
      reason: 'moved away',
    );
    await Future.wait(ended.map((event) => event.future)).timeout(timeout);
    for (final entityId in [source, target]) {
      final search = await queries.graphSearch(
        work,
        entityType: 'character',
        entityId: entityId,
      );
      expect(search.totalRelations, 0);
    }
    await commands.removeChange(
      relation,
      snapshotId: change.changeId!,
      expected: change.relation,
    );
    await Future.wait(restored.map((event) => event.future)).timeout(timeout);
    for (final entityId in [source, target]) {
      final search = await queries.graphSearch(
        work,
        entityType: 'character',
        entityId: entityId,
      );
      expect(search.layers.single.relations.single.proof, 'local');
    }
    await commands.deleteRelation(relation);
    await Future.wait(deleted.map((event) => event.future)).timeout(timeout);
    expect(await queries.getRelationById(relation), isNull);
  });

  test(
    'corrections distinguish omitted evidence from explicit clearing',
    () async {
      final chapter = await content.createChapter(title: 'Station');
      final target = await create(chapterId: chapter);
      final row = (await queries.getRelationById(target))!;
      final edited = await commands.correctCurrentFields(
        target,
        expected: row,
        proof: const Optional.present('corrected'),
      );
      expect(edited.relation.chapterId, chapter);
      expect(edited.relation.changeLogs.single.chapterId, chapter);
      final cleared = await commands.correctCurrentFields(
        target,
        expected: edited.relation,
        chapterId: const Optional.present(null),
      );
      expect(cleared.relation.chapterId, isNull);
      expect(cleared.relation.changeLogs.single.chapterId, isNull);
      expect(cleared.relation.changeLogs.single.proof, 'corrected');
      expect(
        await queries.getRelationsForChapterEvidence(work, chapter),
        isEmpty,
      );
    },
  );

  test(
    'evidence follows a moved scene and retired IDs stay in history',
    () async {
      final volume = await content.createVolume(title: 'Volume');
      final chapter = await content.createChapter(
        title: 'Chapter',
        parentId: volume,
      );
      final screenplay = content.screenplayService;
      final initial = await screenplay.createInitialStructure();
      final root = (await db.screenplayDao.getRoot())!;
      final scene = await screenplay.createScene(
        screenplayId: root.id,
        episodeId: initial.episodeId,
        title: 'Scene',
      );
      final choices = relationEvidenceChoicesProvider(work);
      final retired = Completer<void>();
      container.listen(choices, (_, next) {
        if (next.asData?.value.isEmpty == true && !retired.isCompleted) {
          retired.complete();
        }
      });
      final active = await container.read(choices.future);
      expect(
        active.map((c) => c.key),
        unorderedEquals(['chapter:$chapter', 'scene:$scene']),
      );
      final relation = await create(chapterId: chapter);
      await commands.recordChange(
        relation,
        proof: 'new proof',
        reason: 'new scene',
        sceneId: scene,
      );
      final episode = await screenplay.createEpisode(
        seasonId: initial.seasonId,
      );
      await screenplay.moveSceneToEpisodeEnd(scene, episode);
      final locations = await container.read(
        screenplayQueriesProvider(work).future,
      );
      expect(
        (await locations.getSceneLocation(work, scene))!.episodeId,
        episode,
      );
      expect(
        (await queries.getRelationsForSceneEvidence(work, scene)).single.id,
        relation.relationId,
      );
      await content.deleteChapter(chapter);
      await screenplay.deleteScene(scene);
      await retired.future.timeout(timeout);
      expect(await locations.getSceneLocation(work, scene), isNull);
      final retiredRow = (await queries.getRelationById(relation))!;
      expect(retiredRow.sceneId, isNull);
      expect(retiredRow.changeLogs.first.chapterId, chapter);
      expect(retiredRow.changeLogs.last.sceneId, scene);
      final reverted = await commands.removeChange(
        relation,
        snapshotId: retiredRow.changeLogs.last.id,
        expected: retiredRow,
      );
      expect(reverted.relation.chapterId, isNull);
      expect(reverted.relation.changeLogs.single.chapterId, chapter);
    },
  );
}

final class _DelayedClient extends Fake implements RemoteClient {
  _DelayedClient(this.result);
  final Future<EntityRelation?> result;

  @override
  Stream<T> watch<T>(RemoteMethod<T> method, Params args) {
    expect(method.name, 'reading.relation');
    expect(args['workId'], 'work');
    return result.asStream().cast<T>();
  }
}
