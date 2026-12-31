// 职责: 以作品身份装配世界观与素材读写入口，并按作品和类型共享列表观察。
// 关联文件:
//   lib/shared/providers/novel_providers.dart
//   lib/shared/services/document_queries.dart
//   lib/shared/services/document_commands.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/novel_content_database.dart';
import '../models/work_ref.dart';
import 'remote_reading.dart';
import '../services/document_commands.dart';
import '../services/document_queries.dart';
import '../services/documents_service.dart';
import 'novel_providers.dart'
    show resolvedWorkContentProvider, resolvedWorkOverlayProvider;

final documentQueriesProvider = FutureProvider.autoDispose
    .family<DocumentQueries, WorkRef>((ref, work) async {
      final lease = ref.keepAlive();
      try {
        return LocalDocumentQueries(
          await ref.watch(resolvedWorkContentProvider(work).future),
        );
      } finally {
        lease.close();
      }
    });

final documentCommandsProvider = FutureProvider.autoDispose
    .family<DocumentCommands, WorkRef>((ref, work) async {
      if (work.source != localSource) {
        throw StateError('workspace.read_only');
      }
      final lease = ref.keepAlive();
      try {
        final content = ref.watch(resolvedWorkContentProvider(work).future);
        final overlay = ref.watch(resolvedWorkOverlayProvider(work).future);
        final (service, history) = await (content, overlay).wait;
        return LocalDocumentCommands(service, history);
      } finally {
        lease.close();
      }
    });

final documentsProvider = StreamProvider.autoDispose
    .family<List<Document>, ({WorkRef work, String type})>((ref, key) {
      if (key.work.source != localSource) {
        return watchRemoteReading(ref, key.work, remoteDocuments, {
          'type': key.type,
        });
      }
      return ref
          .watch(documentQueriesProvider(key.work).future)
          .asStream()
          .asyncExpand((queries) => queries.watchDocuments(key.work, key.type));
    });

/// 本机选择器交付的路径仅由本机导入流程使用。
final localDocumentImportProvider = FutureProvider.autoDispose
    .family<DocumentsService, WorkRef>((ref, work) async {
      if (work.source != localSource) {
        throw StateError('workspace.read_only');
      }
      final lease = ref.keepAlive();
      try {
        final content = await ref.watch(
          resolvedWorkContentProvider(work).future,
        );
        return content.documentsService;
      } finally {
        lease.close();
      }
    });
