// 职责: 验证历史查询、版本恢复和对话回退在作品与会话之间的隔离。
// 关联文件:
//   lib/shared/services/change_history.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/services/working_overlay.dart

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/services/ai/session_persistence.dart';
import 'package:reveric/shared/services/working_overlay.dart';

import '../../helpers/novel_write_fixture.dart';

void main() {
  final work = localWorkRef('a');
  final other = localWorkRef('b');
  const remote = (source: (sourceId: 'remote'), workId: 'a');
  late AppDatabase app;
  late NovelContentDatabase db;
  late ProviderContainer container;
  late WorkingOverlayService overlay;

  setUp(() async {
    app = AppDatabase.forTest(NativeDatabase.memory());
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    for (final target in [work, other]) {
      await app.novelDao.create(
        id: target.workId,
        title: target.workId,
        description: '',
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
    overlay = await container.read(resolvedWorkOverlayProvider(work).future);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await app.close();
  });

  Future<String> saveDescription(String before, String after) async {
    const path = '/works/a/description';
    final row = await overlay.stageTextChange(
      resourceType: 'novel',
      resourceId: 'a',
      resourcePath: path,
      field: 'description',
      oldText: before,
      newText: after,
      source: workingChangeSourceManual,
    );
    return (await overlay.commitManualSave(
      manualChangeIds: [row.id],
      resourceScopes: const [path],
      manualMessage: 'Manual save',
    ))!;
  }

  test('shared content database keeps work metadata history private', () async {
    final id = await saveDescription('', 'a only');
    final queries = await container.read(
      changeHistoryQueriesProvider(work).future,
    );
    final foreign = await container.read(
      changeHistoryQueriesProvider(other).future,
    );
    expect((await queries.watchCommits(work).first).single.id, id);
    expect(
      (await queries.commitItems(work, commitId: id)).single.newText,
      'a only',
    );
    expect(await foreign.watchCommits(other).first, isEmpty);
    expect(await foreign.commitItems(other, commitId: id), isEmpty);
    expect(await foreign.resourceHistory(other, resourceId: 'a'), isEmpty);
    expect(
      await foreign.pathHistory(other, resourcePath: '/works/a/description'),
      isEmpty,
    );
    expect(() => queries.watchCommits(other), throwsStateError);
    expect(() => queries.watchCommits(remote), throwsStateError);

    final commands = await container.read(
      changeHistoryCommandsProvider(other).future,
    );
    expect(() => commands.rollbackCommit(work, commitId: id), throwsStateError);
    expect(
      () => commands.rollbackCommit(remote, commitId: id),
      throwsStateError,
    );
    expect(
      () => commands.rollbackCommit(other, commitId: id, resourceId: ''),
      throwsArgumentError,
    );
    expect(
      await commands.rollbackCommit(other, commitId: id),
      RestoreResourceResult.skipped,
    );
    expect(
      await commands.restoreResourceToCommit(
        other,
        commitId: id,
        resourceId: 'a',
      ),
      RestoreResourceResult.failed,
    );
    expect((await app.novelDao.get('a'))!.description, 'a only');
    expect((await app.novelDao.get('b'))!.description, isEmpty);

    final owner = await container.read(
      changeHistoryCommandsProvider(work).future,
    );
    expect(
      await owner.rollbackCommit(work, commitId: id, resourceId: 'a'),
      RestoreResourceResult.restored,
    );
    expect((await app.novelDao.get('a'))!.description, isEmpty);
    expect(
      await owner.restoreResourceToCommit(work, commitId: id, resourceId: 'a'),
      RestoreResourceResult.restored,
    );
    expect((await app.novelDao.get('a'))!.description, 'a only');
  });

  test(
    'open commit details refresh when a manual save amends the commit',
    () async {
      final id = await saveDescription('', 'first');
      final items = changeCommitItemsProvider(work: work, commitId: id);
      final amended = Completer<void>();
      container.listen(items, (_, next) {
        if (next.value?.length == 2 && !amended.isCompleted) {
          amended.complete();
        }
      });
      expect((await container.read(items.future)).single.newText, 'first');
      expect(await saveDescription('first', 'second'), id);
      await amended.future.timeout(const Duration(seconds: 3));
      expect(
        (await container.read(items.future)).map((item) => item.newText),
        unorderedEquals(['first', 'second']),
      );
    },
  );

  test(
    'a matching turn ID from another session is never rolled back',
    () async {
      final content = await container.read(
        resolvedWorkContentProvider(work).future,
      );
      final chapters = <String>[];
      for (final session in ['first', 'second']) {
        await AiSessionPersistenceService(
          app,
          work.workId,
        ).upsertSession(id: session, title: session, mode: 'chat');
        final chapter = await content.createChapter(
          siblingOrder: chapters.length,
          title: session,
        );
        chapters.add(chapter);
        await overlay.stageTextChange(
          resourcePath: '/chapters/$chapter/content',
          resourceType: 'chapters',
          resourceId: chapter,
          field: 'content',
          oldText: '',
          newText: session,
          source: workingChangeSourceAi,
          sourceSessionId: session,
          sourceTurnId: 'shared-turn',
        );
      }
      final wrong = await container.read(
        changeHistoryCommandsProvider(other).future,
      );
      await expectLater(
        wrong.rollbackTurns(
          (work: other, sessionId: 'first'),
          turnIds: ['shared-turn'],
          retainedMessages: [],
        ),
        throwsStateError,
      );
      expect((await content.getChapterById(chapters[0]))!.content, 'first');
      final commands = await container.read(
        changeHistoryCommandsProvider(work).future,
      );
      final result = await commands.rollbackTurns(
        (work: work, sessionId: 'first'),
        turnIds: ['shared-turn'],
        retainedMessages: [],
      );
      expect(result.rolledBack, 1);
      expect((await content.getChapterById(chapters[0]))!.content, isEmpty);
      expect((await content.getChapterById(chapters[1]))!.content, 'second');
    },
  );
}
