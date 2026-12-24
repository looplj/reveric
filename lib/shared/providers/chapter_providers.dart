// 职责: 按来源和作品装配章节读写，隔离目录、正文和阅读位置的订阅。
// 关联文件:
//   lib/shared/providers/novel_providers.dart
//   lib/shared/services/chapter_queries.dart
//   lib/shared/services/chapter_commands.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/chapter.dart';
import '../models/work_ref.dart';
import 'remote_reading.dart';
import '../services/chapter_commands.dart';
import '../services/chapter_queries.dart';
import 'novel_providers.dart'
    show resolvedWorkContentProvider, resolvedWorkOverlayProvider;

final chapterQueriesProvider = FutureProvider.autoDispose
    .family<ChapterQueries, WorkRef>((ref, work) async {
      final lease = ref.keepAlive();
      try {
        final content = await ref.watch(
          resolvedWorkContentProvider(work).future,
        );
        return LocalChapterQueries(content);
      } finally {
        lease.close();
      }
    });

final chapterCommandsProvider = FutureProvider.autoDispose
    .family<ChapterCommands, WorkRef>((ref, work) async {
      if (work.source != localSource) {
        throw StateError('workspace.read_only');
      }
      final lease = ref.keepAlive();
      try {
        final (content, overlay) = await (
          ref.watch(resolvedWorkContentProvider(work).future),
          ref.watch(resolvedWorkOverlayProvider(work).future),
        ).wait;
        return LocalChapterCommands(content, overlay);
      } finally {
        lease.close();
      }
    });

final chapterTreeProvider = StreamProvider.autoDispose
    .family<List<Chapter>, WorkRef>((ref, work) {
      if (work.source != localSource) {
        return watchRemoteReading(ref, work, remoteChapterTree);
      }
      return ref
          .watch(chapterQueriesProvider(work).future)
          .asStream()
          .asyncExpand((queries) => queries.watchChapterTree(work));
    });

final chapterByIdProvider = StreamProvider.autoDispose
    .family<Chapter?, ChapterRef>((ref, target) {
      if (target.work.source != localSource) {
        return watchRemoteReading(ref, target.work, remoteChapter, {
          'chapterId': target.chapterId,
        });
      }
      return ref
          .watch(chapterQueriesProvider(target.work).future)
          .asStream()
          .asyncExpand((queries) => queries.watchChapterById(target));
    });

final chapterContentByIdProvider = StreamProvider.autoDispose
    .family<Chapter?, ChapterRef>((ref, target) {
      if (target.work.source != localSource) {
        return watchRemoteReading(ref, target.work, remoteChapterBody, {
          'chapterId': target.chapterId,
        });
      }
      return ref
          .watch(chapterQueriesProvider(target.work).future)
          .asStream()
          .asyncExpand((queries) => queries.watchChapterContentById(target));
    });

final lastWrittenChapterProvider = StreamProvider.autoDispose
    .family<Chapter?, WorkRef>((ref, work) {
      return ref
          .watch(chapterQueriesProvider(work).future)
          .asStream()
          .asyncExpand((queries) => queries.watchLastWrittenChapter(work));
    });

final lastEditedChapterProvider = StreamProvider.autoDispose
    .family<Chapter?, WorkRef>((ref, work) {
      return ref
          .watch(chapterQueriesProvider(work).future)
          .asStream()
          .asyncExpand((queries) => queries.watchLastEditedChapter(work));
    });
