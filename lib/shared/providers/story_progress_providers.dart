// 职责: 按作品装配故事状态读写契约，订阅当前快照。
// 关联文件:
//   lib/shared/providers/novel_providers.dart
//   lib/shared/services/story_progress_queries.dart
//   lib/shared/services/story_progress_commands.dart
//   lib/shared/widgets/story_progress_panel.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/novel_content_database.dart';
import '../models/work_ref.dart';
import 'remote_reading.dart';
import '../services/story_progress_commands.dart';
import '../services/story_progress_queries.dart';
import 'novel_providers.dart' show resolvedWorkContentProvider;

final storyProgressQueriesProvider = FutureProvider.autoDispose
    .family<StoryProgressQueries, WorkRef>((ref, work) async {
      final lease = ref.keepAlive();
      try {
        return LocalStoryProgressQueries(
          await ref.watch(resolvedWorkContentProvider(work).future),
        );
      } finally {
        lease.close();
      }
    });

final storyProgressCommandsProvider = FutureProvider.autoDispose
    .family<StoryProgressCommands, WorkRef>((ref, work) async {
      if (work.source != localSource) {
        throw StateError('workspace.read_only');
      }
      final lease = ref.keepAlive();
      try {
        return LocalStoryProgressCommands(
          await ref.watch(resolvedWorkContentProvider(work).future),
        );
      } finally {
        lease.close();
      }
    });

final currentStateSnapshotProvider = StreamProvider.autoDispose
    .family<NovelStateSnapshot?, WorkRef>((ref, work) async* {
      if (work.source != localSource) {
        yield* watchRemoteReading(ref, work, remoteSnapshot);
        return;
      }
      final queries = await ref.watch(
        storyProgressQueriesProvider(work).future,
      );
      yield* queries.watchCurrent(work);
    });

final overviewAgentRuleCountProvider = StreamProvider.autoDispose
    .family<int, WorkRef>((ref, work) async* {
      final queries = await ref.watch(
        storyProgressQueriesProvider(work).future,
      );
      yield* queries.watchAgentRuleCount(work);
    });
