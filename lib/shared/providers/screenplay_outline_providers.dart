// 职责: 按作品装配分集大纲读写，按集隔离场次和节拍订阅。
// 关联文件:
//   lib/shared/providers/novel_providers.dart
//   lib/shared/providers/screenplay_providers.dart
//   lib/shared/services/screenplay_outline_queries.dart
//   lib/shared/services/screenplay_outline_commands.dart

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../models/screenplay.dart';
import '../models/work_ref.dart';
import '../services/screenplay_outline_commands.dart';
import '../services/screenplay_outline_queries.dart';
import 'novel_providers.dart';

part 'screenplay_outline_providers.g.dart';

@riverpod
Future<ScreenplayOutlineQueries> screenplayOutlineQueries(
  Ref ref,
  WorkRef work,
) async {
  final lease = ref.keepAlive();
  try {
    final content = await ref.watch(resolvedWorkContentProvider(work).future);
    return LocalScreenplayOutlineQueries(content);
  } finally {
    lease.close();
  }
}

@riverpod
Future<ScreenplayOutlineCommands> screenplayOutlineCommands(
  Ref ref,
  WorkRef work,
) async {
  if (work.source != localSource) {
    throw StateError('workspace.read_only');
  }
  final lease = ref.keepAlive();
  try {
    final (content, overlay) = await (
      ref.watch(resolvedWorkContentProvider(work).future),
      ref.watch(resolvedWorkOverlayProvider(work).future),
    ).wait;
    return LocalScreenplayOutlineCommands(content, overlay);
  } finally {
    lease.close();
  }
}

@riverpod
Stream<List<ScreenplayOutlineEntry>> screenplayOutline(
  Ref ref,
  WorkRef work,
  String episodeId,
) {
  return ref
      .watch(screenplayOutlineQueriesProvider(work).future)
      .asStream()
      .asyncExpand(
        (queries) => queries.watchOutline((work: work, episodeId: episodeId)),
      );
}

@riverpod
Stream<List<ScreenplayBeatSummary>> screenplayBeats(
  Ref ref,
  WorkRef work,
  String episodeId,
) {
  return ref
      .watch(screenplayOutlineQueriesProvider(work).future)
      .asStream()
      .asyncExpand(
        (queries) => queries.watchBeats((work: work, episodeId: episodeId)),
      );
}
