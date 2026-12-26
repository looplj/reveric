// 职责: 验证故事进度的作品隔离、快照并发校验、历史与概览订阅。
// 关联文件:
//   lib/shared/providers/story_progress_providers.dart
//   lib/shared/services/story_progress_commands.dart
//   lib/shared/services/story_progress_queries.dart

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart'
    show novelProvider, novelContentServiceProvider;
import 'package:reveric/shared/providers/remote_access_providers.dart';
import 'package:reveric/shared/providers/story_progress_providers.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/remote_access/reading.dart';
import 'package:reveric/shared/services/story_progress_queries.dart';

import '../../helpers/fake_remote_client.dart';
import '../../helpers/novel_fixture.dart';

void main() {
  const work = (source: localSource, workId: 'shared');
  const remote = (source: (sourceId: 'remote'), workId: 'shared');
  const path = 'memory:story-progress';
  late NovelContentDatabase db;
  late NovelContentService content;
  late ProviderContainer container;

  setUp(() {
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    content = NovelContentService(db);
    final novel = buildTestNovel(id: work.workId, databasePath: path);
    container = ProviderContainer.test(
      overrides: [
        novelProvider(work).overrideWith((ref) => Stream.value(novel)),
        novelContentServiceProvider(path).overrideWithValue(content),
        storyProgressQueriesProvider(
          remote,
        ).overrideWith((ref) async => const _RemoteProgress()),
        remoteClientProvider(remote.source).overrideWithValue(
          FakeRemoteClient(
            streams: {
              remoteSnapshot.name: (_) =>
                  const _RemoteProgress().watchCurrent(remote),
            },
          ),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test(
    'commands resolve without a page and reject other works or sources',
    () async {
      final commands = await container
          .read(storyProgressCommandsProvider(work).future)
          .timeout(const Duration(seconds: 5));
      await commands.edit(work, expectedId: null, content: '初始快照');
      final queries = await container.read(
        storyProgressQueriesProvider(work).future,
      );
      final first = (await queries.getCurrent(work))!;
      expect(first.createdBy, novelStateSnapshotCreatedByUser);
      expect(await commands.write(work, content: '初始快照'), isFalse);
      expect(() => commands.write(work, content: '  '), throwsArgumentError);
      for (final target in [remote, localWorkRef('another')]) {
        expect(() => queries.getCurrent(target), throwsStateError);
        expect(() => queries.watchCurrent(target), throwsStateError);
        expect(() => queries.watchAgentRuleCount(target), throwsStateError);
        expect(() => commands.write(target, content: '错误作品'), throwsStateError);
        expect(
          () => commands.edit(target, expectedId: first.id, content: '错误作品'),
          throwsStateError,
        );
      }
      await expectLater(
        container.read(storyProgressCommandsProvider(remote).future),
        throwsStateError,
      );
      expect(await db.select(db.novelStateSnapshots).get(), [first]);
    },
  );

  test(
    'external updates reach the right snapshot and rule count only',
    () async {
      final localState = currentStateSnapshotProvider(work);
      final remoteState = currentStateSnapshotProvider(remote);
      final localRules = overviewAgentRuleCountProvider(work);
      final remoteRules = overviewAgentRuleCountProvider(remote);
      final updated = Completer<void>();
      final counted = Completer<void>();
      container.listen(localState, (_, next) {
        if (!updated.isCompleted && next.value?.content == '外部写入') {
          updated.complete();
        }
      });
      container.listen(localRules, (_, next) {
        if (!counted.isCompleted && next.value == 1) {
          counted.complete();
        }
      });
      container.listen(remoteState, (_, _) {});
      container.listen(remoteRules, (_, _) {});
      expect(await container.read(localState.future), isNull);
      expect(await container.read(localRules.future), 0);
      expect((await container.read(remoteState.future))?.content, '远端');
      expect(await container.read(remoteRules.future), 7);

      await content.writeCurrentStateSnapshot(content: '外部写入');
      await content.upsertAgentRule(
        AgentRule(
          id: 'rule',
          name: '人物',
          content: '保留角色名',
          enabled: true,
          sortOrder: 0,
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
          deletedAt: notDeletedSentinel,
        ),
      );
      await (
        updated.future,
        counted.future,
      ).wait.timeout(const Duration(seconds: 5));
      expect(container.read(remoteState).requireValue?.content, '远端');
      expect(container.read(remoteRules).requireValue, 7);
    },
  );

  test('a pending edit cannot supersede an external version', () async {
    final commands = await container.read(
      storyProgressCommandsProvider(work).future,
    );
    final queries = await container.read(
      storyProgressQueriesProvider(work).future,
    );
    expect(await commands.write(work, content: '原稿'), isTrue);
    final original = (await queries.getCurrent(work))!;
    final locked = Completer<void>();
    final release = Completer<void>();
    final external = db.transaction(() async {
      await db.novelStateSnapshotDao.createSnapshot(content: '最新快照');
      locked.complete();
      await release.future;
    });
    await locked.future.timeout(const Duration(seconds: 5));
    final stale = expectLater(
      commands.edit(work, expectedId: original.id, content: '过时草稿'),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'story_progress.snapshot_changed',
        ),
      ),
    );
    release.complete();
    await external;
    await stale;
    await expectLater(
      commands.edit(work, expectedId: null, content: '过时的首次编辑'),
      throwsStateError,
    );
    expect((await queries.getCurrent(work))!.content, '最新快照');
    expect(
      (await db.novelStateSnapshotDao.getById(original.id))?.status,
      novelStateSnapshotStatusSuperseded,
    );
    expect(await db.select(db.novelStateSnapshots).get(), hasLength(2));
  });
}

final class _RemoteProgress implements StoryProgressQueries {
  const _RemoteProgress();

  @override
  Future<NovelStateSnapshot?> getCurrent(WorkRef work) async =>
      NovelStateSnapshot(
        id: 'remote-state',
        content: '远端',
        status: novelStateSnapshotStatusActive,
        createdBy: novelStateSnapshotCreatedByChronicler,
        createdAt: DateTime.utc(2026),
      );

  @override
  Stream<NovelStateSnapshot?> watchCurrent(WorkRef work) =>
      Stream.fromFuture(getCurrent(work));

  @override
  Stream<int> watchAgentRuleCount(WorkRef work) => Stream.value(7);
}
