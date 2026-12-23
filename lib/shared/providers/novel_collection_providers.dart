// 职责: 按来源装配集合读写入口，将集合查询与本机导航顺序组合为书架状态。
// 关联文件:
//   lib/shared/services/novel_collection_queries.dart
//   lib/shared/services/novel_collection_commands.dart
//   lib/shared/services/collection_order.dart
//   lib/shared/models/novel_collection.dart
//   lib/shared/providers/novel_providers.dart
import 'dart:convert';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../models/novel.dart';
import '../models/novel_collection.dart';
import '../models/work_ref.dart';
import '../services/remote_access/library.dart';
import 'remote_access_providers.dart';
import 'workspace_capabilities.dart';
import '../services/collection_order.dart';
import '../services/novel_collection_commands.dart';
import '../services/novel_collection_queries.dart';
import 'novel_providers.dart';

part 'novel_collection_providers.g.dart';

@riverpod
NovelCollectionQueries novelCollectionQueries(Ref ref, SourceRef source) {
  if (source != localSource) {
    return RemoteNovelCollectionQueries(
      ref.watch(remoteClientProvider(source)),
    );
  }
  return LocalNovelCollectionQueries(
    ref.watch(appDatabaseProvider).novelCollectionDao,
  );
}

@riverpod
NovelCollectionCommands novelCollectionCommands(Ref ref, SourceRef source) {
  final access = ref.watch(shelfCapabilitiesProvider(source));
  if (!access.canEdit || !access.online) {
    throw StateError('workspace.read_only');
  }
  return LocalNovelCollectionCommands(
    ref.watch(appDatabaseProvider).novelCollectionDao,
  );
}

@riverpod
Stream<List<LibraryCollection>> novelCollections(Ref ref, SourceRef source) =>
    ref
        .watch(novelCollectionQueriesProvider(source))
        .watchDefinitions()
        .map(
          (rows) => [
            for (final row in rows) LibraryCollection(row, source: source),
          ],
        );

/// [contentKind] 是作品区的类型筛选，null 表示全部类型。
@riverpod
Stream<Map<String, int?>> collectionCounts(
  Ref ref,
  SourceRef source,
  String? contentKind,
) => ref
    .watch(novelCollectionQueriesProvider(source))
    .watchCounts(contentKind: contentKind);

@riverpod
Stream<List<Novel>> collectionWorks(
  Ref ref,
  SourceRef source,
  String id,
  String? contentKind,
) => ref
    .watch(novelCollectionQueriesProvider(source))
    .watchWorks(id, contentKind: contentKind);

String collectionWorkIdsKey(Iterable<String> ids) =>
    jsonEncode(ids.toSet().toList()..sort());

@riverpod
Stream<Map<String, Set<String>>> collectionMemberships(
  Ref ref,
  SourceRef source,
  String workIdsKey,
) => ref
    .watch(novelCollectionQueriesProvider(source))
    .watchMembership((jsonDecode(workIdsKey) as List).cast<String>().toSet());

@riverpod
CollectionOrderService collectionOrderService(Ref ref, SourceRef source) =>
    CollectionOrderService(
      ref.watch(appDatabaseProvider).appSettingsDao,
      source,
    );

@riverpod
Stream<List<String>?> collectionOrder(Ref ref, SourceRef source) =>
    ref.watch(collectionOrderServiceProvider(source)).watch();

@riverpod
Future<List<LibraryCollection>> orderedCollections(
  Ref ref,
  SourceRef source,
) async {
  final definitionsFuture = ref.watch(novelCollectionsProvider(source).future);
  final savedFuture = ref.watch(collectionOrderProvider(source).future);
  final definitions = await definitionsFuture;
  final saved = await savedFuture;
  return orderCollections(definitions, saved);
}
