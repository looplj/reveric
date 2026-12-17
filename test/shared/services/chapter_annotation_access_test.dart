// 职责: 验证章节批注与高亮的来源隔离、并发更新、软删除和改稿后的引文定位。
// 关联文件:
//   lib/shared/providers/chapter_highlight_provider.dart
//   lib/shared/services/chapter_annotation_queries.dart
//   lib/shared/services/chapter_annotation_commands.dart
//   lib/shared/services/novel_content.dart
//   lib/shared/database/novel_content_daos/chapter_dao.dart

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/chapter_highlight_provider.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/services/chapter_annotation_commands.dart';
import 'package:reveric/shared/services/chapter_annotation_queries.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/utils/chapter_comment_anchor.dart';
import 'package:reveric/shared/utils/chapter_highlight_anchor.dart';

void main() {
  final work = localWorkRef('novel');
  const remote = (source: (sourceId: 'remote'), workId: 'novel');
  const body = '江面上有一盏灯。';
  const range = (start: 4, end: 7);
  late NovelContentDatabase db;
  late NovelContentService content;
  late ProviderContainer container;
  late ChapterAnnotationCommands commands;
  late ChapterRef target;
  late Completer<List<ChapterHighlight>> delayed;

  setUp(() async {
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    content = NovelContentService(db, novelId: work.workId);
    delayed = Completer<List<ChapterHighlight>>();
    container = ProviderContainer.test(
      overrides: [
        resolvedWorkContentProvider(work).overrideWith((ref) async => content),
        chapterAnnotationQueriesProvider(
          remote,
        ).overrideWith((ref) async => _DelayedQueries(delayed.future)),
      ],
    );
    final chapterId = await content.createChapter(title: '甲', content: body);
    target = (work: work, chapterId: chapterId);
    commands = await container.read(
      chapterAnnotationCommandsProvider(work).future,
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<String> comment(ChapterRef chapter, String text) =>
      commands.createComment(
        chapter,
        start: range.start,
        end: range.end,
        quote: '一盏灯',
        content: text,
      );

  test('a late source cannot replace or mutate a same-ID chapter', () async {
    final queries = await container.read(
      chapterAnnotationQueriesProvider(work).future,
    );
    final other = (work: remote, chapterId: target.chapterId);
    final localMarks = chapterHighlightsProvider(target);
    final remoteMarks = chapterHighlightsProvider(other);
    final changed = Completer<void>();
    container.listen(remoteMarks, (_, _) {});
    final pending = container.read(remoteMarks.future);
    container.listen(localMarks, (_, next) {
      if (!changed.isCompleted && next.value?.isNotEmpty == true) {
        changed.complete();
      }
    });
    expect(await container.read(localMarks.future), isEmpty);
    await commands.writeHighlight(
      target,
      expectedContent: body,
      selection: range,
    );
    await changed.future.timeout(const Duration(seconds: 5));
    final mark = (await container.read(localMarks.future)).single;
    expect(mark.quote, '一盏灯');
    delayed.complete([]);
    expect(await pending, isEmpty);
    expect((await container.read(localMarks.future)).single, mark);

    for (final owner in [remote, localWorkRef('different')]) {
      final foreign = (work: owner, chapterId: target.chapterId);
      expect(() => queries.watchHighlights(foreign), throwsStateError);
      expect(() => comment(foreign, '别的作品'), throwsStateError);
      expect(
        () => commands.setHighlightColor(
          foreign,
          highlightId: mark.id,
          colorArgb: 123,
        ),
        throwsStateError,
      );
    }
    await expectLater(
      container.read(chapterAnnotationCommandsProvider(remote).future),
      throwsStateError,
    );
  });

  test(
    'partial comment writes preserve concurrent additions, resolution and deletion',
    () async {
      final queries = await container.read(chapterQueriesProvider(work).future);
      final ids = await Future.wait([
        comment(target, '第一条'),
        comment(target, '第二条'),
      ]);
      final updated = queries
          .watchChapterContentById(target)
          .firstWhere(
            (row) =>
                row?.comments?.any((c) => c.isResolved && c.content == '编辑') ==
                true,
          );
      await Future.wait([
        commands.updateComment(
          target,
          commentId: ids.first,
          content: const Optional.present('编辑'),
        ),
        commands.updateComment(
          target,
          commentId: ids.first,
          resolved: const Optional.present(true),
        ),
        commands.deleteComment(target, commentId: ids.last),
      ]);
      expect(
        (await updated.timeout(const Duration(seconds: 5)))!.content,
        body,
      );
      await expectLater(
        commands.updateComment(
          target,
          commentId: ids.last,
          content: const Optional.present('迟到的更新'),
        ),
        throwsStateError,
      );
      final row = (await queries.getChapterById(target))!;
      expect(row.comments, hasLength(2));
      final removed = row.comments!.singleWhere((c) => c.id == ids.last);
      expect(removed.isDeleted, isTrue);
      expect(removed.content, '第二条');
      final visible = resolveChapterComments(
        content: row.content,
        comments: row.comments!,
      );
      expect(visible.single.comment.id, ids.first);
      expect(visible.single.comment.isResolved, isTrue);
      expect(visible.single.comment.content, '编辑');
    },
  );

  test(
    'anchors follow a rewrite and cannot be applied to another or deleted chapter',
    () async {
      final annotations = await container.read(
        chapterAnnotationQueriesProvider(work).future,
      );
      final chapters = await container.read(
        chapterQueriesProvider(work).future,
      );
      final secondId = await content.createChapter(title: '乙', content: body);
      final second = (work: work, chapterId: secondId);
      final id = await comment(target, '标记');
      await commands.writeHighlight(
        target,
        expectedContent: body,
        selection: range,
      );
      const revised = '此刻，$body';
      await content.updateChapterContentPartial(
        chapterId: target.chapterId,
        content: const Optional.present(revised),
      );
      final row = (await chapters.getChapterById(target))!;
      final note = row.comments!.single;
      final mark = (await annotations.watchHighlights(target).first).single;
      expect(
        resolveChapterCommentAnchor(content: row.content, comment: note)?.start,
        7,
      );
      expect(ChapterHighlightText(row.content).resolve(mark)?.start, 7);
      expect((await chapters.getChapterById(second))!.comments, isNull);
      expect(await annotations.watchHighlights(second).first, isEmpty);
      await expectLater(
        commands.deleteComment(second, commentId: id),
        throwsStateError,
      );
      await expectLater(
        commands.setHighlightColor(second, highlightId: mark.id, colorArgb: 1),
        throwsStateError,
      );
      await commands.setHighlightColor(
        target,
        highlightId: mark.id,
        colorArgb: 1,
      );
      await content.updateChapterContentPartial(
        chapterId: target.chapterId,
        content: const Optional.present('不再有原引文。'),
      );
      final changed = (await chapters.getChapterById(target))!;
      expect(
        resolveChapterCommentAnchor(content: changed.content, comment: note),
        isNull,
      );
      expect(ChapterHighlightText(changed.content).resolve(mark), isNull);
      await db.chapterDao.softDelete(target.chapterId);
      expect(await annotations.watchHighlights(target).first, isEmpty);
      await expectLater(comment(target, '软删除后'), throwsStateError);
      await expectLater(
        commands.setHighlightColor(
          target,
          highlightId: mark.id,
          colorArgb: null,
        ),
        throwsStateError,
      );
      await db.chapterDao.restore(target.chapterId);
      expect(
        (await annotations.watchHighlights(target).first).single.colorArgb,
        1,
      );
      expect((await chapters.getChapterById(target))!.comments!.single.id, id);
    },
  );
}

final class _DelayedQueries implements ChapterAnnotationQueries {
  const _DelayedQueries(this.result);
  final Future<List<ChapterHighlight>> result;

  @override
  Stream<List<ChapterHighlight>> watchHighlights(ChapterRef target) =>
      result.asStream();
}
