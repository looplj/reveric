// 职责: 验证伏笔读写的来源隔离、订阅回流、部分更新及审阅回滚。
// 关联文件:
//   lib/shared/providers/foreshadowing_providers.dart
//   lib/shared/services/foreshadowing_commands.dart
//   lib/shared/services/foreshadowing_queries.dart

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/foreshadowing_edit.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/remote_access_providers.dart';
import 'package:reveric/shared/services/foreshadowing_queries.dart';
import 'package:reveric/shared/services/remote_access/reading.dart';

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
        foreshadowingQueriesProvider(other).overrideWith(
          (ref) async => _OtherQueries(
            await ref.watch(foreshadowingQueriesProvider(work).future),
          ),
        ),
        remoteClientProvider(other.source).overrideWith(
          (ref) => FakeRemoteClient(
            streams: {
              remoteForeshadowings.name: (_) => ref
                  .read(foreshadowingQueriesProvider(work).future)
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
    'a command without listeners resolves the work and isolates the same object ID',
    () async {
      final commands = await container.read(
        foreshadowingCommandsProvider(work).future,
      );
      final id = await commands.create(work, title: 'clue');
      final target = (work: work, foreshadowingId: id);
      expect(
        (await container.read(foreshadowingProvider(target).future))?.title,
        'clue',
      );
      final local = foreshadowingsProvider(work);
      final remote = foreshadowingsProvider(other);
      final removed = Completer<void>();
      container.listen(local, (_, value) {
        if (value.value?.isEmpty == true && !removed.isCompleted) {
          removed.complete();
        }
      });
      container.listen(remote, (_, _) {});
      expect((await container.read(local.future)).single.title, 'clue');
      expect((await container.read(remote.future)).single.title, 'other');
      expect(
        () => commands.delete((work: other, foreshadowingId: id)),
        throwsStateError,
      );
      expect(
        () =>
            commands.delete((work: localWorkRef('wrong'), foreshadowingId: id)),
        throwsStateError,
      );
      await expectLater(
        container.read(foreshadowingCommandsProvider(other).future),
        throwsStateError,
      );
      await commands.delete(target);
      await removed.future.timeout(const Duration(seconds: 3));
      expect(
        (await db.select(db.foreshadowings).getSingle()).deletedAt,
        isNot(notDeletedSentinel),
      );
    },
  );

  test(
    'editing the draft does not overwrite an external change or partially save invalid positions',
    () async {
      final commands = await container.read(
        foreshadowingCommandsProvider(work).future,
      );
      final queries = await container.read(
        foreshadowingQueriesProvider(work).future,
      );
      final content = await container.read(
        resolvedWorkContentProvider(work).future,
      );
      final chapter = await content.createChapter(
        siblingOrder: 0,
        title: 'one',
      );
      final id = await commands.create(
        work,
        title: 'first',
        setupChapterId: chapter,
      );
      final target = (work: work, foreshadowingId: id);
      final before = (await queries.get(target))!;
      final edit = ForeshadowingEdit.between(
        foreshadowingDraft(before),
        foreshadowingDraft(before.copyWith(payoff: 'paid')),
      );
      await commands.update(
        target,
        const ForeshadowingEdit(setup: Optional.present('external')),
      );
      await commands.update(target, edit);
      await expectLater(
        commands.update(
          target,
          const ForeshadowingEdit(
            payoff: Optional.present('lost'),
            setupChapterId: Optional.present('unknown'),
          ),
        ),
        throwsFormatException,
      );
      final current = (await queries.get(target))!;
      expect(current.payoff, 'paid');
      expect(current.setup, 'external');
      expect(current.setupChapterId, chapter);
      final changes = await commands.saveChanges(
        target,
        const ForeshadowingEdit(setupChapterId: Optional.present(null)),
        agent: (sessionId: 'session', turnId: 'turn', toolName: 'Write'),
      );
      expect(changes.single.sourceTurnId, 'turn');
      expect((await queries.get(target))!.setupChapterId, isNull);
      final overlay = await container.read(
        resolvedWorkOverlayProvider(work).future,
      );
      await overlay.rejectWorkingChange(changes.single.id);
      expect((await queries.get(target))!.setupChapterId, chapter);
      await commands.saveChanges(
        target,
        const ForeshadowingEdit(title: Optional.present('second')),
      );
      expect((await queries.get(target))!.title, 'second');
      expect(await overlay.getChangeCommits(), isNotEmpty);
    },
  );
}

final class _OtherQueries implements ForeshadowingQueries {
  _OtherQueries(this.inner);
  final ForeshadowingQueries inner;

  @override
  Stream<List<Foreshadowing>> watchAll(WorkRef work) => inner
      .watchAll(localWorkRef(work.workId))
      .map(
        (rows) => [
          for (final row in rows) row.copyWith(title: work.source.sourceId),
        ],
      );

  @override
  Future<List<Foreshadowing>> getAll(WorkRef work) => watchAll(work).first;

  @override
  Future<Foreshadowing?> get(ForeshadowingRef target) async => (await getAll(
    target.work,
  )).where((row) => row.id == target.foreshadowingId).firstOrNull;
}
