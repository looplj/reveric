// 职责: 以作品身份装配图鉴条目读写入口，并按作品和类型共享列表观察。
// 关联文件:
//   lib/shared/providers/novel_providers.dart
//   lib/shared/services/item_queries.dart
//   lib/shared/services/item_commands.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/novel_content_database.dart';
import '../models/work_ref.dart';
import 'remote_reading.dart';
import '../services/item_commands.dart';
import '../services/item_queries.dart';
import 'novel_providers.dart'
    show resolvedWorkContentProvider, resolvedWorkOverlayProvider;

final itemQueriesProvider = FutureProvider.autoDispose
    .family<ItemQueries, WorkRef>((ref, work) async {
      final lease = ref.keepAlive();
      try {
        return LocalItemQueries(
          await ref.watch(resolvedWorkContentProvider(work).future),
        );
      } finally {
        lease.close();
      }
    });

final itemCommandsProvider = FutureProvider.autoDispose
    .family<ItemCommands, WorkRef>((ref, work) async {
      if (work.source != localSource) {
        throw StateError('workspace.read_only');
      }
      final lease = ref.keepAlive();
      try {
        final content = ref.watch(resolvedWorkContentProvider(work).future);
        final overlay = ref.watch(resolvedWorkOverlayProvider(work).future);
        final (service, history) = await (content, overlay).wait;
        return LocalItemCommands(service, history);
      } finally {
        lease.close();
      }
    });

final itemsProvider = StreamProvider.autoDispose
    .family<List<Item>, ({WorkRef work, String type})>((ref, key) {
      if (key.work.source != localSource) {
        return watchRemoteReading(ref, key.work, remoteItems, {
          'type': key.type,
        });
      }
      return ref
          .watch(itemQueriesProvider(key.work).future)
          .asStream()
          .asyncExpand((queries) => queries.watchItems(key.work, key.type));
    });
