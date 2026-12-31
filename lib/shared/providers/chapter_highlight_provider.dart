// 职责: 按作品装配章节批注与高亮命令，按完整章节身份订阅手动高亮。
// 关联文件:
//   lib/shared/providers/novel_providers.dart
//   lib/shared/services/chapter_annotation_queries.dart
//   lib/shared/services/chapter_annotation_commands.dart
//   lib/shared/widgets/chapter/highlight_selection.dart
//   lib/desktop/widgets/workspace/chapter_comment_session.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/novel_content_database.dart';
import '../models/work_ref.dart';
import '../services/chapter_annotation_commands.dart';
import '../services/chapter_annotation_queries.dart';
import 'novel_providers.dart' show resolvedWorkContentProvider;

final chapterAnnotationQueriesProvider = FutureProvider.autoDispose
    .family<ChapterAnnotationQueries, WorkRef>((ref, work) async {
      final lease = ref.keepAlive();
      try {
        return LocalChapterAnnotationQueries(
          await ref.watch(resolvedWorkContentProvider(work).future),
        );
      } finally {
        lease.close();
      }
    });

final chapterAnnotationCommandsProvider = FutureProvider.autoDispose
    .family<ChapterAnnotationCommands, WorkRef>((ref, work) async {
      if (work.source != localSource) {
        throw StateError('workspace.read_only');
      }
      final lease = ref.keepAlive();
      try {
        return LocalChapterAnnotationCommands(
          await ref.watch(resolvedWorkContentProvider(work).future),
        );
      } finally {
        lease.close();
      }
    });

final chapterHighlightsProvider = StreamProvider.autoDispose
    .family<List<ChapterHighlight>, ChapterRef>((ref, target) {
      return ref
          .watch(chapterAnnotationQueriesProvider(target.work).future)
          .asStream()
          .asyncExpand((queries) => queries.watchHighlights(target));
    });
