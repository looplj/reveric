// 职责: 装配作品内容库与工作区服务，并在删除内容库前等待所属聊天运行态收尾。
// 关联文件:
//   lib/shared/database/app_database.dart
//   lib/shared/database/novel_content_database.dart
//   lib/shared/services/novel_write.dart
//   lib/shared/services/working_overlay.dart
//   lib/shared/providers/ai_providers.dart
import 'dart:async';
import 'tool_operations.dart';
import 'relation_providers.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart'
    show FutureProvider, Provider;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../database/app_database.dart';
import '../database/novel_content_database.dart';
import '../models/ai_session_mode.dart';
import '../models/work_ref.dart';
import '../services/remote_access/library.dart';
import 'remote_access_providers.dart';
import 'workspace_capabilities.dart';
import '../services/ai/session_persistence.dart';
import '../services/change_history.dart';
import '../services/novel_content.dart';
import '../services/novel_write.dart';
import '../services/novel_commands.dart';
import '../services/novel_queries.dart';
import '../services/novel_export.dart';
import '../services/image_library_service.dart';
import '../services/working_overlay.dart';
import '../services/working_change_summary.dart';
import '../services/working_changes.dart';
import 'production_media.dart' show mediaLibraryServiceProvider;
import 'ai_providers.dart' show AiChatCancelSource, aiChatRuntimeProvider;
import 'mcp_server_providers.dart' show mcpServerServiceProvider;

export 'chapter_providers.dart';
export 'story_progress_providers.dart';
export 'character_providers.dart';
export 'foreshadowing_providers.dart';
export 'document_providers.dart';
export 'item_providers.dart';
export 'outline_providers.dart';

part 'novel_providers.g.dart';

@Riverpod(keepAlive: true)
AppDatabase appDatabase(Ref ref) {
  final database = AppDatabase();
  ref.onDispose(database.close);
  return database;
}

@Riverpod(keepAlive: true)
ImageLibraryService imageLibraryService(Ref ref) {
  return ImageLibraryService(
    ref.watch(appDatabaseProvider),
    () => ref.read(mediaLibraryServiceProvider),
  );
}

@riverpod
Stream<List<AssetRow>> imageAssets(
  Ref ref,
  String? novelId, {
  String? purpose,
}) {
  return ref
      .watch(appDatabaseProvider)
      .imageAssetDao
      .watchAssets(novelId: novelId, purpose: purpose);
}

@riverpod
Stream<List<ImageBatchRow>> imageBatches(
  Ref ref,
  String? novelId, {
  String? purpose,
}) {
  return ref
      .watch(appDatabaseProvider)
      .imageAssetDao
      .watchBatches(novelId: novelId, purpose: purpose);
}

@riverpod
Stream<List<ImageBatchSlotRow>> imageBatchSlots(Ref ref, String batchId) {
  return ref.watch(appDatabaseProvider).imageAssetDao.watchSlots(batchId);
}

/// 作品读取的唯一装配点；测试和其他来源替换这一处。
@riverpod
NovelQueries novelQueries(Ref ref, SourceRef source) {
  if (source != localSource) {
    return RemoteNovelQueries(ref.watch(remoteClientProvider(source)));
  }
  return LocalNovelQueries(ref.watch(appDatabaseProvider));
}

@riverpod
Stream<List<Novel>> novels(Ref ref, SourceRef source) {
  return ref.watch(novelQueriesProvider(source)).watchWorks(source);
}

/// 回收站中的作品。
@riverpod
Stream<List<Novel>> deletedNovels(Ref ref) {
  final database = ref.watch(appDatabaseProvider);
  return database.novelDao.watchDeleted();
}

@riverpod
Stream<Novel?> novel(Ref ref, WorkRef work) {
  return ref.watch(novelQueriesProvider(work.source)).watchWork(work);
}

/// 页面发起的作品写入入口；远程书架仅开放空作品创建。
@riverpod
NovelCommands novelCommands(Ref ref, SourceRef source) {
  final access = ref.watch(shelfCapabilitiesProvider(source));
  if (source != localSource && access.canCreate && access.online) {
    return RemoteNovelCommands(ref.watch(remoteClientProvider(source)));
  }
  if (!access.canEdit || !access.online) {
    throw StateError('workspace.read_only');
  }
  return LocalNovelCommands(ref.watch(novelWriteServiceProvider));
}

@riverpod
NovelWriteService novelWriteService(Ref ref) {
  final database = ref.watch(appDatabaseProvider);
  final container = ref.container;
  return NovelWriteService(
    database,
    imageLibraryService: ref.watch(imageLibraryServiceProvider),
    aroundDeleteNovel: (novelId, delete) {
      final server = container.read(mcpServerServiceProvider.exists)
          ? container.read(mcpServerServiceProvider)
          : null;
      return server?.workAccess.whileWorkClosed(novelId, delete) ?? delete();
    },

    onBeforeDeleteContentDatabase: (novelId, databasePath) async {
      // 包含已隐藏和子会话：仍在收尾的执行体也不能访问即将关闭的内容库。
      final sessions = await (database.select(
        database.aiChatSessions,
      )..where((row) => row.novelId.equals(novelId))).get();
      final runtimes = [
        for (final session in sessions)
          if (container.read(aiChatRuntimeProvider(session.id).exists))
            (
              session.id,
              container.read(aiChatRuntimeProvider(session.id).notifier),
            ),
      ];
      await Future.wait([
        for (final (_, runtime) in runtimes)
          runtime.stopAll(source: AiChatCancelSource.workDeleted),
      ]);
      for (final (sessionId, _) in runtimes) {
        container.invalidate(aiChatRuntimeProvider(sessionId));
      }
      // 内容服务依赖 novelWriteService，删除时由容器统一清理，避免 Ref 反向访问依赖者。
      container.invalidate(workingOverlayServiceProvider(databasePath));
      container.invalidate(novelContentServiceProvider(databasePath));
      container.invalidate(novelContentDatabaseProvider(databasePath));
      await Future<void>.delayed(Duration.zero);
    },
  );
}

@Riverpod(keepAlive: true)
NovelContentDatabase novelContentDatabase(Ref ref, String databasePath) {
  final database = NovelContentDatabase(databasePath);
  ref.onDispose(database.close);
  return database;
}

@riverpod
NovelContentService novelContentService(Ref ref, String databasePath) {
  final database = ref.watch(novelContentDatabaseProvider(databasePath));
  final novelWriteService = ref.watch(novelWriteServiceProvider);
  return NovelContentService(
    database,
    novelWriteService: novelWriteService,
    imageLibraryService: ref.watch(imageLibraryServiceProvider),
  );
}

@riverpod
NovelExportService novelExport(Ref ref, String databasePath) {
  final contentService = ref.watch(novelContentServiceProvider(databasePath));
  return NovelExportService(contentService);
}

@riverpod
WorkingOverlayService workingOverlayService(Ref ref, String databasePath) {
  final contentDatabase = ref.watch(novelContentDatabaseProvider(databasePath));
  final contentService = ref.watch(novelContentServiceProvider(databasePath));
  final novelWriteService = ref.watch(novelWriteServiceProvider);
  return WorkingOverlayService(
    contentDatabase,
    contentService,
    novelWriteService: novelWriteService,
    readNovel: ref.watch(appDatabaseProvider).novelDao.get,
  );
}

/// 只按登记路径重建内容服务。纯 read 启动时 keepAlive 只延迟销毁，
/// StreamProvider 仍可能暂停，首帧到达前额外持有活动订阅。
Future<String> _resolveWorkPath(Ref ref, WorkRef work) async {
  if (work.source != localSource) {
    throw StateError('workspace.source_unavailable');
  }
  final provider = novelProvider(work);
  final subscription = ref.container.listen(provider, (_, _) {});
  try {
    final path = await ref.watch(
      provider.selectAsync(
        (novel) => novel?.id == work.workId ? novel?.contentDatabasePath : null,
      ),
    );
    if (path == null || path.isEmpty) {
      throw StateError('workspace.work_unavailable');
    }
    return path;
  } finally {
    subscription.close();
  }
}

final resolvedWorkContentProvider = FutureProvider.autoDispose
    .family<NovelContentService, WorkRef>((ref, work) async {
      final lease = ref.keepAlive();
      try {
        final path = await _resolveWorkPath(ref, work);
        final service = ref.watch(
          workContentServiceProvider((path: path, novelId: work.workId)),
        );
        return service;
      } finally {
        lease.close();
      }
    });

final resolvedWorkOverlayProvider = FutureProvider.autoDispose
    .family<WorkingOverlayService, WorkRef>((ref, work) async {
      final lease = ref.keepAlive();
      try {
        final path = await _resolveWorkPath(ref, work);
        final service = ref.watch(
          workOverlayServiceProvider((path: path, novelId: work.workId)),
        );
        return service;
      } finally {
        lease.close();
      }
    });

final workContentServiceProvider = Provider.autoDispose
    .family<NovelContentService, ({String path, String novelId})>(
      (ref, work) => ref
          .watch(novelContentServiceProvider(work.path))
          .forNovel(work.novelId),
    );

final workOverlayServiceProvider = Provider.autoDispose
    .family<WorkingOverlayService, ({String path, String novelId})>(
      (ref, work) => ref
          .watch(workingOverlayServiceProvider(work.path))
          .forNovel(work.novelId),
    );

@riverpod
Future<WorkingChangeQueries> workingChangeQueries(Ref ref, WorkRef work) async {
  final lease = ref.keepAlive();
  try {
    return LocalWorkingChangeQueries(
      await ref.watch(resolvedWorkOverlayProvider(work).future),
    );
  } finally {
    lease.close();
  }
}

@riverpod
Future<WorkingChangeCommands> workingChangeCommands(
  Ref ref,
  WorkRef work,
) async {
  if (work.source != localSource) {
    throw StateError('workspace.read_only');
  }
  final lease = ref.keepAlive();
  try {
    return LocalWorkingChangeCommands(
      await ref.watch(resolvedWorkOverlayProvider(work).future),
    );
  } finally {
    lease.close();
  }
}

@riverpod
Stream<List<WorkingChange>> workingChanges(Ref ref, WorkRef work) {
  return ref
      .watch(workingChangeQueriesProvider(work).future)
      .asStream()
      .asyncExpand((queries) => queries.watchChanges(work));
}

@riverpod
Stream<List<WorkingChange>> sessionChanges(
  Ref ref,
  WorkRef work,
  String? sessionId,
) {
  if (sessionId == null || sessionId.isEmpty) {
    return Stream.value(const <WorkingChange>[]);
  }
  return ref
      .watch(workingChangeQueriesProvider(work).future)
      .asStream()
      .asyncExpand(
        (queries) =>
            queries.watchSessionChanges((work: work, sessionId: sessionId)),
      );
}

@riverpod
Stream<List<WorkingFieldReview>> workingFieldReviews(
  Ref ref,
  WorkRef work,
  List<WorkingChange> changes,
) {
  // 作品元数据在应用库中，不会触发内容库的表更新通知。
  if (changes.any((row) => row.resourceType == 'novel')) {
    ref.watch(novelProvider(work));
  }
  return ref
      .watch(workingChangeQueriesProvider(work).future)
      .asStream()
      .asyncExpand((queries) => queries.watchFieldReviews(work, changes));
}

@riverpod
Future<ChangeHistoryQueries> changeHistoryQueries(Ref ref, WorkRef work) async {
  final lease = ref.keepAlive();
  try {
    return LocalChangeHistoryQueries(
      await ref.watch(resolvedWorkOverlayProvider(work).future),
    );
  } finally {
    lease.close();
  }
}

@riverpod
Future<ChangeHistoryCommands> changeHistoryCommands(
  Ref ref,
  WorkRef work,
) async {
  if (work.source != localSource) {
    throw StateError('workspace.read_only');
  }
  final lease = ref.keepAlive();
  try {
    // 同一次解析绑定回滚目标和截断消息的内容库，避免会话沿用旧路径。
    final path = await _resolveWorkPath(ref, work);
    return LocalChangeHistoryCommands(
      ref.watch(workOverlayServiceProvider((path: path, novelId: work.workId))),
      ref.watch(
        aiSessionPersistenceServiceProvider(
          novelId: work.workId,
          databasePath: path,
        ),
      ),
      ref.watch(novelContentDatabaseProvider(path)),
    );
  } finally {
    lease.close();
  }
}

@riverpod
Stream<List<ChangeCommit>> changeCommits(
  Ref ref, {
  required WorkRef work,
  int? limit,
}) {
  return ref
      .watch(changeHistoryQueriesProvider(work).future)
      .asStream()
      .asyncExpand((queries) => queries.watchCommits(work, limit: limit));
}

@riverpod
Future<List<ChangeCommitItem>> changeCommitItems(
  Ref ref, {
  required WorkRef work,
  required String commitId,
}) async {
  // 手动保存可能追加到当前提交，提交 ID 不变也要刷新明细。
  ref.watch(changeCommitsProvider(work: work));
  final queries = await ref.watch(changeHistoryQueriesProvider(work).future);
  return queries.commitItems(work, commitId: commitId);
}

@riverpod
Future<List<ChangeCommitItem>> changeCommitResourceItems(
  Ref ref, {
  required WorkRef work,
  required String commitId,
  required String resourceId,
}) async {
  ref.watch(changeCommitsProvider(work: work));
  final queries = await ref.watch(changeHistoryQueriesProvider(work).future);
  return queries.commitItems(work, commitId: commitId, resourceId: resourceId);
}

@riverpod
Future<List<ChangeCommitItem>> resourceChangeHistory(
  Ref ref, {
  required WorkRef work,
  required String resourcePath,
  int? limit,
}) async {
  ref.watch(changeCommitsProvider(work: work));
  final queries = await ref.watch(changeHistoryQueriesProvider(work).future);
  return queries.pathHistory(work, resourcePath: resourcePath, limit: limit);
}

@riverpod
Future<List<ChangeCommitItem>> resourceIdChangeHistory(
  Ref ref, {
  required WorkRef work,
  required String resourceId,
  int? limit,
}) async {
  ref.watch(changeCommitsProvider(work: work));
  final queries = await ref.watch(changeHistoryQueriesProvider(work).future);
  return queries.resourceHistory(work, resourceId: resourceId, limit: limit);
}

@Riverpod(keepAlive: true)
AiSessionPersistenceService aiSessionPersistenceService(
  Ref ref, {
  required String novelId,
  String? databasePath,
}) {
  final database = ref.watch(appDatabaseProvider);
  final novelContentDatabase = databasePath != null
      ? ref.watch(novelContentDatabaseProvider(databasePath))
      : null;
  return AiSessionPersistenceService(
    database,
    novelId,
    novelContentDatabase: novelContentDatabase,
    operationRecords: ref.watch(toolOperationRegistryProvider).forSession,
  );
}

final _excludedSpecialModes = [
  AiSessionMode.council.value,
  AiSessionMode.monologue.value,
  AiSessionMode.theater.value,
  AiSessionMode.roleplay.value,
];

@riverpod
Stream<List<AiChatSession>> aiChatSessions(
  Ref ref, {
  required String novelId,
  String? databasePath,
}) {
  final service = ref.watch(
    aiSessionPersistenceServiceProvider(
      novelId: novelId,
      databasePath: databasePath,
    ),
  );
  return service.watchSessionsExcludingModes(_excludedSpecialModes);
}

/// 当前小说的 chat 会话总数（不含 council / monologue / theater / roleplay）。
///
/// 用于 setup_phase 门控等只需数量的场景；用 SQL COUNT，不加载会话列表。
@riverpod
Stream<int> novelChatSessionCount(
  Ref ref, {
  required String novelId,
  String? databasePath,
}) {
  final service = ref.watch(
    aiSessionPersistenceServiceProvider(
      novelId: novelId,
      databasePath: databasePath,
    ),
  );
  return service.watchChatSessionCountExcludingModes(_excludedSpecialModes);
}

@riverpod
Stream<({List<AiChatSession> sessions, bool hasMore})> aiChatSessionsPage(
  Ref ref, {
  required String novelId,
  String? databasePath,
  required int limit,
}) {
  final service = ref.watch(
    aiSessionPersistenceServiceProvider(
      novelId: novelId,
      databasePath: databasePath,
    ),
  );
  return service
      .watchSessionsExcludingModes(_excludedSpecialModes, limit: limit + 1)
      .map((sessions) {
        final hasMore = sessions.length > limit;
        return (
          sessions: hasMore ? sessions.take(limit).toList() : sessions,
          hasMore: hasMore,
        );
      });
}

/// 监听当前 novel 在 `novel_states` 表中持久化的 active chat session id。
///
/// 进入 NovelEditor 时若 `initialSessionId` 为空，应优先使用该 id 还原上次
/// active 的 chat 会话，而不是 fallback 到「最近更新」的会话。
@riverpod
Stream<String?> activeChatSessionId(
  Ref ref, {
  required String novelId,
  String? databasePath,
}) {
  final service = ref.watch(
    aiSessionPersistenceServiceProvider(
      novelId: novelId,
      databasePath: databasePath,
    ),
  );
  return service.watchActiveSessionId();
}

@riverpod
Stream<List<AiChatSession>> aiChatSessionsByMode(
  Ref ref, {
  required String novelId,
  String? databasePath,
  required String mode,
}) {
  final service = ref.watch(
    aiSessionPersistenceServiceProvider(
      novelId: novelId,
      databasePath: databasePath,
    ),
  );
  return service.watchSessionsByMode(mode);
}

@riverpod
Stream<List<RelationSummary>> entityRelations(
  Ref ref, {
  required WorkRef work,
  required String entityType,
  required String entityId,
  String? relationType,
}) {
  return ref
      .watch(relationQueriesProvider(work).future)
      .asStream()
      .asyncExpand(
        (queries) => queries.watchRelationsForEntity(
          work,
          entityType: entityType,
          entityId: entityId,
          relationType: relationType,
        ),
      );
}
