// 职责: 在已配对设备间订阅书架、集合，并由电脑创建空作品。
// 关联文件:
//   lib/shared/providers/novel_providers.dart
//   lib/shared/providers/novel_collection_providers.dart
//   lib/shared/services/remote_access/works.dart
//   lib/shared/services/remote_access/rpc.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../database/app_database.dart' show Novel, NovelCollection;
import '../../models/collections/filter.dart';
import '../../models/content_kind.dart';
import '../../models/novel_cover_input.dart';
import '../../models/optional.dart';
import '../../models/work_ref.dart';
import '../../providers/async_read.dart';
import '../../providers/novel_collection_providers.dart';
import '../../providers/novel_providers.dart';
import '../novel_collection_queries.dart';
import '../novel_commands.dart';
import '../novel_queries.dart';
import '../novel_write.dart';
import 'rpc.dart';
import 'subscriptions.dart';

Params _encodeWork(Novel value) =>
    value.toJson()..remove('contentDatabasePath');

Novel _decodeWork(Params row) =>
    Novel.fromJson({...row, 'tags': (row['tags'] as List).cast<String>()});

RemoteMethod<List<Novel>> _list(String name) => RemoteMethod(
  name,
  (rows) => rows.map(_encodeWork).toList(),
  (value) => (value as List).cast<Params>().map(_decodeWork).toList(),
);

final _shelf = _list('library.works');
final _members = _list('library.collectionWorks');
final _work = RemoteMethod<Novel?>(
  'library.work',
  (work) => work == null ? null : _encodeWork(work),
  (value) => value == null ? null : _decodeWork(value as Params),
);
final _collections = RemoteMethod<List<NovelCollection>>(
  'library.collections',
  (rows) => [
    for (final row in rows) {...row.toJson(), 'filter': row.filter?.raw},
  ],
  (value) => [
    for (final row in (value as List).cast<Params>())
      NovelCollection.fromJson({
        ...row,
        'filter': row['filter'] == null
            ? null
            : CollectionFilter.parse(row['filter']),
      }),
  ],
);
final _counts = RemoteMethod<Map<String, int?>>(
  'library.counts',
  (value) => value,
  (value) => (value as Params).cast<String, int?>(),
);
final _membership = RemoteMethod<Map<String, Set<String>>>(
  'library.membership',
  (value) => value.map((key, ids) => MapEntry(key, ids.toList())),
  (value) => (value as Params).map(
    (key, ids) => MapEntry(key, (ids as List).cast<String>().toSet()),
  ),
);

// null 表示书名冲突，输入框沿用本机的重名提示。
final _create = RemoteMethod<String?>(
  'library.create',
  (id) => id,
  (value) => value as String?,
);

void registerLibraryRoutes(RemoteRouter router, ProviderContainer container) {
  router.stream(
    _shelf,
    (_) => watchProvider(container, novelsProvider(localSource)),
  );
  router.stream(
    _work,
    (args) =>
        watchProvider(container, novelProvider(localWorkRef(args['workId']))),
  );
  router.handle(
    _work,
    (args) => container.withProvider(
      novelQueriesProvider(localSource),
      (queries) => args.containsKey('title')
          ? queries.findWorkByTitle(localSource, args['title'])
          : queries.getWork(localWorkRef(args['workId'])),
    ),
  );
  router.stream(
    _collections,
    (_) => watchProvider(
      container,
      novelCollectionsProvider(localSource),
    ).map((items) => [for (final item in items) item.record]),
  );
  router.stream(
    _counts,
    (args) => watchProvider(
      container,
      collectionCountsProvider(localSource, args['kind']),
    ),
  );
  router.stream(
    _members,
    (args) => watchProvider(
      container,
      collectionWorksProvider(localSource, args['id'], args['kind']),
    ),
  );
  router.stream(
    _membership,
    (args) => watchProvider(
      container,
      collectionMembershipsProvider(
        localSource,
        collectionWorkIdsKey((args['ids'] as List).cast<String>()),
      ),
    ),
  );
  router.handle(_create, (args) async {
    final kind = args['kind'] as String;
    final title = (args['title'] as String).trim();
    if (title.isEmpty) {
      throw ArgumentError('library.empty_title');
    }
    try {
      return await container.withProvider(
        novelCommandsProvider(localSource),
        (commands) => kind == contentKindCanvas
            ? commands.createCanvas(defaultTitle: title)
            : commands.createNovel(
                title: title,
                description: '',
                contentKind: kind,
                setNovelOnboardingEligible: false,
              ),
      );
    } on NovelTitleConflictException {
      return null;
    }
  }, command: true);
}

final class RemoteNovelQueries implements NovelQueries {
  const RemoteNovelQueries(this.client);
  final RemoteClient client;

  @override
  Stream<List<Novel>> watchWorks(SourceRef source) => client.watch(_shelf, {});

  @override
  Stream<Novel?> watchWork(WorkRef work) =>
      client.watch(_work, {'workId': work.workId});

  @override
  Future<Novel?> getWork(WorkRef work) =>
      client.call(_work, {'workId': work.workId});

  @override
  Future<Novel?> findWorkByTitle(SourceRef source, String title) =>
      client.call(_work, {'title': title});
}

final class RemoteNovelCollectionQueries implements NovelCollectionQueries {
  const RemoteNovelCollectionQueries(this.client);
  final RemoteClient client;

  @override
  Stream<List<NovelCollection>> watchDefinitions() =>
      client.watch(_collections, {});

  @override
  Stream<Map<String, int?>> watchCounts({String? contentKind}) =>
      client.watch(_counts, {'kind': contentKind});

  @override
  Stream<List<Novel>> watchWorks(String id, {String? contentKind}) =>
      client.watch(_members, {'id': id, 'kind': contentKind});

  @override
  Stream<Map<String, Set<String>>> watchMembership(Set<String> workIds) =>
      client.watch(_membership, {'ids': workIds.toList()});
}

final class RemoteNovelCommands implements NovelCommands {
  const RemoteNovelCommands(this.client);
  final RemoteClient client;

  // 弹层中的命令对象随提交释放，未收到回执的创建请求随设备连接保留。
  static final _unconfirmed =
      Expando<({String kind, String title, String id})>();

  Future<String> _createEmpty(String kind, String title) async {
    final last = _unconfirmed[client];
    final id = last != null && last.kind == kind && last.title == title
        ? last.id
        : const Uuid().v4();
    _unconfirmed[client] = null;
    try {
      final result = await client.call(_create, {
        'kind': kind,
        'title': title,
      }, commandId: id);
      if (result == null) {
        throw NovelTitleConflictException(title);
      }
      return result;
    } on StateError catch (error) {
      if (error.message == 'workspace.source_unavailable') {
        _unconfirmed[client] = (kind: kind, title: title, id: id);
      }
      rethrow;
    }
  }

  @override
  Future<String> createCanvas({required String defaultTitle}) =>
      _createEmpty(contentKindCanvas, defaultTitle);

  @override
  Future<String> createNovel({
    required String title,
    required String description,
    String? authorName,
    String? coverSourcePath,
    List<String>? tags,
    String? category,
    String? type,
    String contentKind = contentKindNovel,
    String? sourceNovelId,
    int? plannedEpisodeCount,
    bool setNovelOnboardingEligible = true,
    bool draft = false,
  }) => _createEmpty(contentKind, title);

  @override
  Future<String> createQuickStartNovel({required String untitledTitle}) =>
      throw StateError('workspace.read_only');

  @override
  Future<String> createQuickStartScreenplay({required String defaultTitle}) =>
      throw StateError('workspace.read_only');

  @override
  Future<void> clearNovelDraft(WorkRef work) =>
      throw StateError('workspace.read_only');

  @override
  Future<void> deleteNovel(WorkRef work) =>
      throw StateError('workspace.read_only');

  @override
  Future<void> updateNovelStatus({
    required WorkRef work,
    required String status,
  }) => throw StateError('workspace.read_only');

  @override
  Future<void> updateNovel({
    required WorkRef work,
    Optional<String> title = const Optional.absent(),
    Optional<String> description = const Optional.absent(),
    Optional<String> authorName = const Optional.absent(),
    Optional<String> category = const Optional.absent(),
    Optional<List<String>> tags = const Optional.absent(),
    Optional<String> type = const Optional.absent(),
    Optional<String?> sourceNovelId = const Optional.absent(),
    Optional<NovelCoverInput?> cover = const Optional.absent(),
  }) => throw StateError('workspace.read_only');
}
