// 职责: 验证改动审阅的作品归属、字段回退、会话自动提交与并发接受。
// 关联文件:
//   lib/shared/services/working_changes.dart
//   lib/shared/services/working_overlay.dart
//   lib/shared/providers/novel_providers.dart

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/services/working_overlay.dart';

import '../../helpers/novel_write_fixture.dart';

void main() {
  final first = localWorkRef('first');
  final second = localWorkRef('second');
  const remote = (source: (sourceId: 'remote'), workId: 'first');
  late ProviderContainer container;
  late NovelContentDatabase db;
  late AppDatabase app;

  setUp(() async {
    app = AppDatabase.forTest(NativeDatabase.memory());
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    for (final work in [first, second]) {
      await app.novelDao.create(
        id: work.workId,
        title: work.workId,
        description: 'before',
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
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await app.close();
  });

  Future<WorkingChange> stage(
    WorkRef work,
    String turn, {
    String session = 's',
  }) async {
    final overlay = await container.read(
      resolvedWorkOverlayProvider(work).future,
    );
    return overlay.stageTextChange(
      resourcePath: '/works/${work.workId}/description',
      resourceType: 'novel',
      resourceId: work.workId,
      field: 'description',
      oldText: (await app.novelDao.get(work.workId))!.description,
      newText: '${work.workId}-$turn',
      source: workingChangeSourceAi,
      sourceSessionId: session,
      sourceTurnId: turn,
    );
  }

  test(
    'a shared content database keeps metadata reviews and writes separate',
    () async {
      final a = await stage(first, 't');
      final b = await stage(second, 't');
      final queries = await container.read(
        workingChangeQueriesProvider(first).future,
      );
      final commands = await container.read(
        workingChangeCommandsProvider(first).future,
      );
      final other = await container.read(
        workingChangeCommandsProvider(second).future,
      );
      final overlay = await container.read(
        resolvedWorkOverlayProvider(first).future,
      );
      expect((await overlay.getWorkingChanges()).single.id, a.id);
      expect(await overlay.getWorkingChangeById(b.id), isNull);
      expect(
        await overlay.getWorkingChangesForResource(b.resourcePath),
        isEmpty,
      );
      expect(
        await overlay.rejectWorkingChange(b.id),
        RollbackChangeResult.skipped,
      );
      final session = sessionChangesProvider(first, 's');
      final all = workingChangesProvider(second);
      final reviews = workingFieldReviewsProvider(first, [a, b]);
      container.listen(session, (_, _) {});
      container.listen(all, (_, _) {});
      container.listen(reviews, (_, _) {});
      expect((await container.read(session.future)).single.id, a.id);
      expect((await container.read(all.future)).single.id, b.id);
      final review = (await container.read(reviews.future)).single;
      expect(review.newText, 'first-t');
      for (final target in [second, remote]) {
        expect(() => queries.watchChanges(target), throwsStateError);
        expect(() => commands.accept(target, [a.id]), throwsStateError);
      }
      await expectLater(
        container.read(workingChangeCommandsProvider(remote).future),
        throwsStateError,
      );
      expect(() => other.rollbackFields(second, [review]), throwsStateError);
      expect(
        () => other.rollbackFieldLines(second, review, {'i:1'}),
        throwsStateError,
      );
      expect(await commands.accept(first, [b.id]), isNull);
      expect((await commands.rollbackFields(first, [review])).rolledBack, 1);
      expect((await app.novelDao.get(first.workId))!.description, 'before');
      expect((await app.novelDao.get(second.workId))!.description, 'second-t');
      expect(
        (await db.workingChangeDao.getById(b.id))!.status,
        workingChangeStatusActive,
      );
    },
  );

  test(
    'concurrent acceptance and turn completion commit a change once',
    () async {
      final firstChange = await stage(first, 'one');
      final nextTurn = await stage(first, 'two');
      final nextSession = await stage(first, 'three', session: 'other');
      final commands = await container.read(
        workingChangeCommandsProvider(first).future,
      );
      final session = (work: first, sessionId: 's');
      final results = await Future.wait([
        commands.commitSession(session, sourceTurnIds: {'one'}),
        commands.accept(first, [firstChange.id, firstChange.id]),
      ]);
      expect(results.nonNulls, hasLength(1));
      final items = await db.changeCommitDao.getItemsByCommit(
        results.nonNulls.single,
      );
      expect(items.single.workingChangeId, firstChange.id);
      expect(
        (await db.workingChangeDao.getById(nextTurn.id))!.status,
        workingChangeStatusActive,
      );
      await commands.commitSession(session);
      expect(
        (await db.workingChangeDao.getById(nextTurn.id))!.status,
        workingChangeStatusCommitted,
      );
      expect(
        (await db.workingChangeDao.getById(nextSession.id))!.status,
        workingChangeStatusActive,
      );
    },
  );

  test(
    'bulk acceptance preserves order and rolls back all batches on failure',
    () async {
      final template = await stage(first, 'first');
      final foreign = await stage(second, 'second');
      final ids = List.generate(401, (i) => 'change-$i');
      await db.batch((batch) {
        batch.insertAll(db.workingChanges, [
          for (final id in ids) template.copyWith(id: id),
          template.copyWith(id: 'manual', source: workingChangeSourceManual),
          template.copyWith(
            id: 'rejected',
            status: workingChangeStatusRejected,
          ),
        ]);
      });
      final commands = await container.read(
        workingChangeCommandsProvider(first).future,
      );
      final selection = [
        foreign.id,
        'missing',
        'manual',
        'rejected',
        ...ids.reversed,
        ids.last,
      ];
      await db.customStatement(
        "CREATE TRIGGER fail_last_item BEFORE INSERT ON change_commit_items "
        "WHEN NEW.working_change_id = 'change-0' "
        "BEGIN SELECT RAISE(ABORT, 'last item failed'); END",
      );
      await expectLater(
        commands.accept(first, selection),
        throwsA(isA<SqliteException>()),
      );
      expect(await db.changeCommitDao.getAll(), isEmpty);
      expect(await db.select(db.changeCommitItems).get(), isEmpty);
      expect(
        (await db.workingChangeDao.getById(ids.last))!.status,
        workingChangeStatusActive,
      );
      await db.customStatement('DROP TRIGGER fail_last_item');
      final commit = await commands.accept(first, selection);
      expect(
        (await db.changeCommitDao.getById(commit!))!.changeCount,
        ids.length,
      );
      final items = await db
          .customSelect(
            'SELECT working_change_id FROM change_commit_items ORDER BY rowid',
          )
          .get();
      expect(
        items.map((row) => row.read<String>('working_change_id')),
        ids.reversed,
      );
      expect(await commands.accept(first, selection), isNull);
      for (final id in [foreign.id, 'manual', template.id]) {
        expect(
          (await db.workingChangeDao.getById(id))!.status,
          workingChangeStatusActive,
        );
      }
    },
  );

  test(
    'manual save includes the legacy description only for its owner',
    () async {
      final own = await stage(first, 'one');
      final foreign = await stage(second, 'two');
      await db.customStatement(
        "UPDATE working_changes SET resource_path = 'profile/description'",
      );
      final commands = await container.read(
        workingChangeCommandsProvider(first).future,
      );
      await commands.saveDescription(first, own.newText!, 'manual');
      expect(
        (await db.workingChangeDao.getById(own.id))!.status,
        workingChangeStatusCommitted,
      );
      expect(
        (await db.workingChangeDao.getById(foreign.id))!.status,
        workingChangeStatusActive,
      );
    },
  );

  test('manual description saves do not amend another work’s commit', () async {
    for (final work in [first, second]) {
      final commands = await container.read(
        workingChangeCommandsProvider(work).future,
      );
      await commands.saveDescription(work, 'before', work.workId);
      expect((await app.novelDao.get(work.workId))!.description, work.workId);
    }
    final commits = await db.changeCommitDao.getAll();
    expect(commits, hasLength(2));
    expect(commits.map((row) => row.changeCount), everyElement(1));
  });
}
