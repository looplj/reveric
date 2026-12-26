// 职责: 验证章节来源隔离、卷章树一致性、并发保存和审阅历史。
// 关联文件:
//   lib/shared/providers/chapter_providers.dart
//   lib/shared/services/chapter_queries.dart
//   lib/shared/services/chapter_commands.dart
//   lib/shared/services/chapter_save.dart

import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/remote_access_providers.dart';
import 'package:reveric/shared/services/chapter_queries.dart';
import 'package:reveric/shared/services/remote_access/reading.dart';
import 'package:reveric/shared/services/working_overlay.dart';

import '../../helpers/fake_remote_client.dart';
import '../../helpers/novel_write_fixture.dart';

void main() {
  final work = localWorkRef('work');
  const remote = (source: (sourceId: 'remote'), workId: 'work');
  late AppDatabase app;
  late NovelContentDatabase db;
  late ProviderContainer container;
  late Completer<Chapter> delayed;

  setUp(() async {
    app = AppDatabase.forTest(NativeDatabase.memory());
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    delayed = Completer<Chapter>();
    await app.novelDao.create(
      id: work.workId,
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
        chapterQueriesProvider(
          remote,
        ).overrideWith((ref) async => _DelayedChapterQueries(delayed.future)),
        remoteClientProvider(remote.source).overrideWithValue(
          FakeRemoteClient(
            streams: {
              remoteChapterBody.name: (_) => Stream.fromFuture(delayed.future),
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
    'headless commands and late results isolate equal chapter IDs by source',
    () async {
      final commands = await container
          .read(chapterCommandsProvider(work).future)
          .timeout(const Duration(seconds: 5));
      final id = await commands.createChapter(work, title: '章节', content: '本机');
      final target = (work: work, chapterId: id);
      final other = (work: remote, chapterId: id);
      final localBody = chapterContentByIdProvider(target);
      final remoteBody = chapterContentByIdProvider(other);
      final emitted = Completer<void>();
      container.listen(remoteBody, (_, _) {});
      final pending = container.read(remoteBody.future);
      container.listen(localBody, (_, value) {
        if (value.value?.content == '新正文' && !emitted.isCompleted) {
          emitted.complete();
        }
      });
      final original = (await container.read(localBody.future))!;
      expect(original.content, '本机');
      final queries = await container.read(chapterQueriesProvider(work).future);
      for (final owner in [remote, localWorkRef('other')]) {
        final foreign = (work: owner, chapterId: id);
        expect(() => queries.getChapterById(foreign), throwsStateError);
        expect(() => commands.deleteChapter(foreign), throwsStateError);
        expect(
          () => commands.createVolume(owner, title: '错卷'),
          throwsStateError,
        );
      }
      await expectLater(
        container.read(chapterCommandsProvider(remote).future),
        throwsStateError,
      );
      await commands.saveChapterChanges(
        target,
        content: const Optional.present('新正文'),
      );
      await emitted.future.timeout(const Duration(seconds: 5));
      delayed.complete(
        Chapter(
          id: id,
          type: original.type,
          siblingOrder: original.siblingOrder,
          content: '远端',
          createdAt: original.createdAt,
          updatedAt: original.updatedAt,
          deletedAt: original.deletedAt,
        ),
      );
      expect((await pending)!.content, '远端');
      expect((await container.read(localBody.future))!.content, '新正文');
      expect((await app.novelDao.get(work.workId))!.wordCount, 3);
    },
  );

  test(
    'tree omits bodies and reflects sibling order, moves and soft deletion',
    () async {
      final commands = await container.read(
        chapterCommandsProvider(work).future,
      );
      final queries = await container.read(chapterQueriesProvider(work).future);
      final left = await commands.createVolume(work, title: '卷一');
      final right = await commands.createVolume(work, title: '卷二');
      final ids = await Future.wait([
        for (final title in ['甲', '乙'])
          commands.createChapter(
            work,
            title: title,
            parentId: left,
            content: '原文',
          ),
      ]);
      final tree = await queries.getChapterTree(work);
      expect(tree.every((row) => row.content.isEmpty), isTrue);
      expect(
        tree
            .where((row) => row.parentId == left)
            .map((row) => row.siblingOrder),
        unorderedEquals([1, 2]),
      );
      final a = (work: work, chapterId: ids.first);
      final b = (work: work, chapterId: ids.last);
      await commands.moveSiblingToPosition(b, 1);
      expect((await queries.getChapterById(b))!.chapterNum, 1);
      expect((await queries.getPreviousChapter(a))!.id, b.chapterId);
      await commands.moveToVolume(b, right);
      final moved = (await queries.getChapterById(b))!;
      expect(
        (moved.parentId, moved.chapterNum, moved.volumeChapterNum),
        (right, 2, 1),
      );
      await expectLater(
        commands.moveToVolume(a, b.chapterId),
        throwsStateError,
      );
      await expectLater(commands.renameVolume(a, '错误'), throwsStateError);
      await commands.deleteChapter((work: work, chapterId: left));
      expect(await queries.getChapterById(a), isNull);
      expect((await queries.getChapterById(b))!.chapterNum, 1);
      expect((await queries.getChapterListStats(work)).totalWordCount, 2);
      await expectLater(
        commands.createChapter(work, title: '无效', parentId: left),
        throwsStateError,
      );
      await expectLater(
        commands.updateChapterStat(a, stat: chapterStatPublished),
        throwsStateError,
      );
      await commands.moveOutOfVolume(b);
      expect((await queries.getChapterById(b))!.parentId, isNull);
      await commands.updateChapterNodeType(b, nodeTypeExtra);
      expect((await queries.getChapterById(b))!.isExtra, isTrue);
    },
  );

  test(
    'interleaved manual and agent edits merge fields and reject stale replacements',
    () async {
      final commands = await container.read(
        chapterCommandsProvider(work).future,
      );
      final queries = await container.read(chapterQueriesProvider(work).future);
      final id = await commands.createChapter(work, title: '初稿', content: '原文');
      final target = (work: work, chapterId: id);
      const write = (sessionId: 's', turnId: 't', toolName: 'Write');
      const edit = (sessionId: 's', turnId: 't', toolName: 'Edit');
      final results = await Future.wait([
        commands.saveChapterChanges(
          target,
          title: const Optional.present('新标题'),
          agent: write,
        ),
        commands.saveChapterChanges(
          target,
          content: const Optional.present('新正文\n\n'),
        ),
      ]);
      expect(results.first.single.sourceTurnId, 't');
      expect(results.first.single.oldText, '初稿');
      expect(results.last.single.oldText, '原文');
      await expectLater(
        commands.saveChapterChanges(
          target,
          content: const Optional.present('覆盖'),
          agent: edit,
          expectedText: '原文',
        ),
        throwsA(isA<WorkingOverlayConflictException>()),
      );
      await commands.updateChapterAnalysis(
        target,
        tension: const Optional.present(5),
        emotion: const Optional.present(['紧张']),
      );
      await commands.updateChapterAnalysis(
        target,
        tension: const Optional.present(null),
      );
      await commands.updateChapterStat(target, stat: chapterStatPublished);
      for (final agent in [write, edit]) {
        await expectLater(
          commands.saveChapterChanges(
            target,
            brief: const Optional.present('未允许'),
            content: const Optional.present('覆盖'),
            agent: agent,
          ),
          throwsStateError,
        );
      }
      await expectLater(
        commands.saveChapterChanges(
          target,
          outline: const Optional.present('未允许'),
          agent: edit,
        ),
        throwsStateError,
      );
      await commands.saveChapterChanges(
        target,
        outline: const Optional.present('新大纲'),
        brief: const Optional.present('摘要'),
        agent: write,
      );
      final row = (await queries.getChapterById(target))!;
      expect(
        (row.title, row.content, row.outline, row.brief),
        ('新标题', '新正文\n\n', '新大纲', '摘要'),
      );
      expect(row.tension, isNull);
      expect(row.emotion, ['紧张']);
    },
  );

  test(
    'formatting fixes the requested chapter set and ignores volumes',
    () async {
      final commands = await container.read(
        chapterCommandsProvider(work).future,
      );
      final queries = await container.read(chapterQueriesProvider(work).future);
      final first = await commands.createChapter(
        work,
        title: '甲',
        content: '原文',
      );
      final second = await commands.createChapter(
        work,
        title: '乙',
        content: '新文',
      );
      await db.chapterDao.insert(
        ChaptersCompanion.insert(
          id: 'volume',
          type: nodeTypeVolume,
          siblingOrder: 3,
          content: const Value('卷说明'),
        ),
      );
      final selection = [first, 'volume'];
      final formatted = await commands.formatAllChapterContents(
        work,
        chapterIds: selection,
        onProgress: (done, total) {
          if (done == 1) {
            selection[1] = second;
          }
        },
      );
      expect(formatted, 1);
      Future<String?> body(String id) =>
          queries.getChapterBodyById((work: work, chapterId: id));
      expect(await body(first), '　　原文');
      expect(await body(second), '新文');
      expect((await db.chapterDao.getById('volume'))!.content, '卷说明');
    },
  );
}

final class _DelayedChapterQueries implements ChapterQueries {
  const _DelayedChapterQueries(this.result);
  final Future<Chapter> result;

  @override
  Stream<Chapter?> watchChapterContentById(ChapterRef target) =>
      Stream.fromFuture(result);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError(invocation.memberName.toString());
}
