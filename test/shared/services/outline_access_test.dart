// 职责: 验证小说大纲的来源隔离、节拍顺序、部分更新与并发审阅。
// 关联文件:
//   lib/shared/providers/outline_providers.dart
//   lib/shared/services/outline_commands.dart
//   lib/shared/services/outline_queries.dart
//   lib/shared/models/outline_edit.dart

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/models/outline.dart';
import 'package:reveric/shared/models/outline_edit.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/remote_access_providers.dart';
import 'package:reveric/shared/services/outline_commands.dart';
import 'package:reveric/shared/services/outline_queries.dart';
import 'package:reveric/shared/services/remote_access/reading.dart';
import 'package:reveric/shared/services/working_overlay.dart';

import '../../helpers/fake_remote_client.dart';
import '../../helpers/novel_write_fixture.dart';

void main() {
  final work = localWorkRef('work');
  const other = (source: (sourceId: 'other'), workId: 'work');
  late ProviderContainer container;
  late NovelContentDatabase db;
  late AppDatabase app;

  setUp(() async {
    app = AppDatabase.forTest(NativeDatabase.memory());
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    await app.novelDao.create(
      id: 'work',
      title: 'work',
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
        outlineQueriesProvider(other).overrideWith(
          (ref) async => _OtherQueries(
            await ref.watch(outlineQueriesProvider(work).future),
          ),
        ),
        remoteClientProvider(other.source).overrideWith(
          (ref) => FakeRemoteClient(
            streams: {
              remoteOutlines.name: (_) => ref
                  .read(outlineQueriesProvider(work).future)
                  .asStream()
                  .asyncExpand((queries) => queries.watchAll(work))
                  .map(
                    (rows) => [
                      for (final row in rows)
                        row.copyWith(title: other.source.sourceId),
                    ],
                  ),
            },
          ),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await app.close();
  });

  test(
    'headless commands isolate equal IDs and reject foreign writes',
    () async {
      final commands = await container.read(
        outlineCommandsProvider(work).future,
      );
      final id = await commands.create(work, defaultTitle: 'main');
      final target = (work: work, documentId: id);
      final remote = (work: other, documentId: id);
      final localStream = outlineProvider(target);
      final remoteStream = outlineProvider(remote);
      final removed = Completer<void>();
      container.listen(localStream, (_, value) {
        if (value.hasValue && value.value == null && !removed.isCompleted) {
          removed.complete();
        }
      });
      container.listen(remoteStream, (_, _) {});
      expect((await container.read(localStream.future))!.title, 'main');
      expect((await container.read(remoteStream.future))!.title, 'other');
      expect(() => commands.delete(remote), throwsStateError);
      expect(() => commands.create(localWorkRef('wrong')), throwsStateError);
      final queries = await container.read(outlineQueriesProvider(work).future);
      expect(() => queries.get(remote), throwsStateError);
      await expectLater(
        container.read(outlineCommandsProvider(other).future),
        throwsStateError,
      );
      await commands.delete(target);
      await removed.future.timeout(const Duration(seconds: 3));
      expect(
        (await db.select(db.outlines).getSingle()).deletedAt,
        isNot(notDeletedSentinel),
      );
    },
  );

  test(
    'a queued edit and reorder preserve fields written by another editor',
    () async {
      final commands = await container.read(
        outlineCommandsProvider(work).future,
      );
      final queries = await container.read(outlineQueriesProvider(work).future);
      final id = await commands.create(
        work,
        defaultTitle: 'main',
        beats: [
          commands.newBeat(work).copyWith(title: 'A'),
          commands.newBeat(work).copyWith(title: 'B'),
        ],
      );
      final target = (work: work, documentId: id);
      final original = (await queries.get(target))!;
      final session = OutlineEditSession(work, original);
      final a = original.beats.first;
      final b = original.beats.last;
      final listUpdated = Completer<OutlineDraft>();
      final detailUpdated = Completer<OutlineDraft>();
      void record(Completer<OutlineDraft> done, OutlineDraft? draft) {
        if (!done.isCompleted && draft?.beats.first.id == b.id) {
          done.complete(draft);
        }
      }

      container.listen(
        outlinesProvider(work),
        (_, value) => record(listUpdated, value.value?.single),
      );
      container.listen(
        outlineProvider(target),
        (_, value) => record(detailUpdated, value.value),
      );
      await container.read(outlinesProvider(work).future);
      await container.read(outlineProvider(target).future);
      await commands.update(
        target,
        OutlineEdit(
          content: const Optional.present('external'),
          beatEdits: {
            a.id: const OutlineBeatEdit(
              content: Optional.present('external A'),
            ),
            b.id: const OutlineBeatEdit(
              status: Optional.present(outlineStatusFinished),
            ),
          },
        ),
      );
      final first = original.copyWith(title: 'renamed');
      await session.save(commands, first);
      await session.save(
        commands,
        first.copyWith(
          beats: [
            b,
            a.copyWith(title: 'A2'),
          ],
        ),
      );
      for (final draft in await Future.wait([
        listUpdated.future,
        detailUpdated.future,
      ]).timeout(const Duration(seconds: 3))) {
        expect(draft.title, 'renamed');
        expect(draft.content, 'external');
        expect(draft.beats.map((beat) => beat.title), ['B', 'A2']);
        expect(draft.beats.first.status, outlineStatusFinished);
        expect(draft.beats.last.content, 'external A');
      }
      await expectLater(
        commands.stageChanges(target, [
          (
            field: 'title',
            oldText: 'renamed',
            newText: 'lost',
            summary: 'rename',
          ),
          (
            field: 'beats',
            oldText: original.encodeTimelineJson(),
            newText: '[]',
            summary: 'stale',
          ),
        ], toolName: 'Write'),
        throwsA(isA<WorkingOverlayConflictException>()),
      );
      expect((await queries.getByTitle(work, 'renamed'))!.beats, hasLength(2));
      expect(await db.select(db.workingChanges).get(), isEmpty);
    },
  );

  test(
    'reordering a stale list cannot remove a concurrently inserted beat',
    () async {
      final commands = await container.read(
        outlineCommandsProvider(work).future,
      );
      final queries = await container.read(outlineQueriesProvider(work).future);
      final id = await commands.create(
        work,
        defaultTitle: 'main',
        beats: [commands.newBeat(work)],
      );
      final target = (work: work, documentId: id);
      final before = (await queries.get(target))!;
      await commands.update(
        target,
        OutlineEdit(
          beats: Optional.present([...before.beats, commands.newBeat(work)]),
        ),
      );
      await expectLater(
        OutlineEditSession(
          work,
          before,
        ).save(commands, before.copyWith(title: 'lost', beats: [])),
        throwsStateError,
      );
      final current = (await queries.get(target))!;
      expect(current.title, 'main');
      expect(current.beats, hasLength(2));
    },
  );
}

final class _OtherQueries implements OutlineQueries {
  _OtherQueries(this.inner);
  final OutlineQueries inner;

  @override
  Stream<List<OutlineDraft>> watchAll(WorkRef work) => inner
      .watchAll(localWorkRef(work.workId))
      .map(
        (rows) => [
          for (final row in rows) row.copyWith(title: work.source.sourceId),
        ],
      );

  @override
  Stream<OutlineDraft?> watch(OutlineRef target) => watchAll(target.work).map(
    (rows) =>
        rows.where((row) => row.documentId == target.documentId).firstOrNull,
  );

  @override
  Future<List<OutlineDraft>> getAll(WorkRef work) => watchAll(work).first;

  @override
  Future<OutlineDraft?> get(OutlineRef target) => watch(target).first;

  @override
  Future<OutlineDraft?> getByTitle(WorkRef work, String title) async =>
      (await getAll(work)).where((row) => row.title == title).firstOrNull;
}
