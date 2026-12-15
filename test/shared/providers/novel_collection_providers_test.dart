// 职责: 验证集合导航顺序持久化及定义与作品独立更新。
// 关联文件:
//   lib/shared/providers/novel_collection_providers.dart
//   lib/shared/models/novel_collection.dart
import 'dart:async';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/novel_collection.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/services/novel_collection_queries.dart';
import 'package:reveric/shared/providers/novel_collection_providers.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/services/initialization/collection_seeds.dart';

void main() {
  late AppDatabase db;
  setUp(() async {
    db = AppDatabase.forTest(NativeDatabase.memory());
    await seedCollections(
      db,
      names: {
        'all': 'All',
        'in_progress': 'In progress',
        'finished': 'Finished',
      },
    );
  });
  tearDown(() => db.close());
  test(
    'normalizes order and preserves new/deleted IDs across containers',
    () async {
      final manual = await db.novelCollectionDao.create(
        name: 'Manual',
        contentKind: contentKindNovel,
      );
      var container = ProviderContainer.test(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
      );
      var sub = container.listen(
        orderedCollectionsProvider(localSource),
        (_, _) {},
      );
      final defaults = await container.read(
        orderedCollectionsProvider(localSource).future,
      );
      expect(defaults.map((c) => c.id), [
        'collection:all',
        'collection:in_progress',
        'collection:finished',
        manual,
      ]);
      await container.read(collectionOrderServiceProvider(localSource)).save(
        defaults,
        [manual, manual, 'missing', 'collection:all', 'collection:finished'],
      );
      sub.close();
      container.dispose();
      container = ProviderContainer.test(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
      );
      sub = container.listen(
        orderedCollectionsProvider(localSource),
        (_, _) {},
      );
      final saved = await container.read(
        orderedCollectionsProvider(localSource).future,
      );
      expect(saved.map((c) => c.id), [
        'collection:all',
        manual,
        'collection:finished',
        'collection:in_progress',
      ]);
      await db.novelCollectionDao.softDelete('collection:finished');
      final definitions = (await db.novelCollectionDao.watchDefinitions().first)
          .map(LibraryCollection.new)
          .toList();
      expect(
        orderCollections(
          definitions,
          saved.map((c) => c.id).toList(),
        ).map((c) => c.id),
        ['collection:all', manual, 'collection:in_progress'],
      );
      sub.close();
      container.dispose();
    },
  );
  test(
    'identical IDs resolve to their own source and order stays on this device',
    () async {
      const other = (sourceId: 'other');
      final remote = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(remote.close);
      await seedCollections(
        remote,
        names: {
          'all': 'Remote',
          'in_progress': 'Remote drafts',
          'finished': 'Remote finished',
        },
      );
      await db.novelDao.create(id: 'same', title: 'Local', description: '');
      await remote.novelDao.create(id: 'same', title: 'Other', description: '');
      await remote.novelDao.create(
        id: 'extra',
        title: 'Extra',
        description: '',
      );
      final container = ProviderContainer.test(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          novelCollectionQueriesProvider(other).overrideWithValue(
            LocalNovelCollectionQueries(remote.novelCollectionDao),
          ),
        ],
      );
      final here = orderedCollectionsProvider(localSource);
      final there = orderedCollectionsProvider(other);
      container.listen(here, (_, _) {});
      container.listen(there, (_, _) {});
      final local = await container.read(here.future);
      final away = await container.read(there.future);
      expect(local.first.name, 'All');
      expect(away.first.name, 'Remote');
      expect(away.first.source, other);
      for (final source in [localSource, other]) {
        final works = collectionWorksProvider(
          source,
          'collection:all',
          contentKindNovel,
        );
        final counts = collectionCountsProvider(source, contentKindNovel);
        container.listen(works, (_, _) {});
        container.listen(counts, (_, _) {});
        final values = await container.read(works.future);
        expect(
          values.singleWhere((w) => w.id == 'same').title,
          source == other ? 'Other' : 'Local',
        );
        expect(
          (await container.read(counts.future))['collection:all'],
          source == other ? 2 : 1,
        );
      }
      await container.read(collectionOrderServiceProvider(other)).save(away, [
        'collection:finished',
      ]);
      final order = await container
          .read(collectionOrderServiceProvider(other))
          .watch()
          .first;
      expect(order, [
        'collection:all',
        'collection:finished',
        'collection:in_progress',
      ]);
      expect(await db.appSettingsDao.get('library.collection_order'), isNull);
      expect(await remote.appSettingsDao.getAll(), isEmpty);
      expect(
        () => container.read(novelCollectionCommandsProvider(other)),
        throwsA(
          predicate(
            (error) => error.toString().contains('workspace.read_only'),
          ),
        ),
      );
    },
  );

  test(
    'membership commands update works, counts and selected members and reject mixed sources',
    () async {
      final container = ProviderContainer.test(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
      );
      final commands = container.read(
        novelCollectionCommandsProvider(localSource),
      );
      final queries = container.read(
        novelCollectionQueriesProvider(localSource),
      );
      await db.novelDao.create(id: 'same', title: 'Local', description: '');
      final work = localWorkRef('same');
      final foreign = (source: (sourceId: 'other'), workId: 'same');
      expect(
        () => commands.create(
          name: 'Invalid',
          contentKind: contentKindNovel,
          works: [foreign],
        ),
        throwsStateError,
      );
      final id = await commands.create(
        name: 'Manual',
        contentKind: contentKindNovel,
      );
      expect(
        () => commands.setMembership(id, [work, foreign], included: true),
        throwsStateError,
      );
      final works = StreamIterator(
        queries.watchWorks(id, contentKind: contentKindNovel),
      );
      final counts = StreamIterator(
        queries.watchCounts(contentKind: contentKindNovel),
      );
      final members = StreamIterator(queries.watchMembership({'same'}));
      addTearDown(works.cancel);
      addTearDown(counts.cancel);
      addTearDown(members.cancel);
      expect(await next(works), isEmpty);
      expect((await next(counts))[id], 0);
      expect(await next(members), isEmpty);
      for (final included in [true, false]) {
        await commands.setMembership(id, [work], included: included);
        expect((await next(works)).map((n) => n.id), included ? ['same'] : []);
        expect((await next(counts))[id], included ? 1 : 0);
        expect(
          await next(members),
          included
              ? {
                  id: {'same'},
                }
              : {},
        );
      }
      await commands.rename(id, 'Renamed');
      final definitions = await queries.watchDefinitions().first;
      expect(definitions.singleWhere((c) => c.id == id).name, 'Renamed');
      expect(definitions.any((c) => c.name == 'Invalid'), isFalse);
      await commands.softDelete(id);
      expect(
        (await queries.watchDefinitions().first).any((c) => c.id == id),
        isFalse,
      );
    },
  );

  test(
    'status, metadata fields, membership, soft deletion and drafts update streams',
    () async {
      await db.novelDao.create(
        id: 'work',
        title: 'Work',
        description: '',
        draft: true,
      );
      final works = StreamIterator(
        db.novelCollectionDao.watchWorks('collection:in_progress'),
      );
      final counts = StreamIterator(db.novelCollectionDao.watchCounts());
      expect(await next(works), isEmpty);
      expect((await next(counts))['collection:all'], 0);
      await (db.update(db.novels)..where((t) => t.id.equals('work'))).write(
        const NovelsCompanion(draft: Value(false)),
      );
      expect((await next(works)).single.id, 'work');
      expect((await next(counts))['collection:all'], 1);
      await (db.update(db.novels)..where((t) => t.id.equals('work'))).write(
        const NovelsCompanion(
          status: Value('finished'),
          tags: Value(['科幻']),
          category: Value('小说'),
          wordCount: Value(123),
        ),
      );
      expect(await next(works), isEmpty);
      expect((await next(counts))['collection:finished'], 1);
      await db.novelDao.softDelete('work');
      expect((await next(counts))['collection:all'], 0);
      await works.cancel();
      await counts.cancel();
      final id = await db.novelCollectionDao.create(
        name: 'Manual',
        contentKind: contentKindNovel,
      );
      await db.novelDao.restore('work');
      final members = StreamIterator(db.novelCollectionDao.watchWorks(id));
      expect(await next(members), isEmpty);
      await db.novelCollectionDao.setMembership(id, ['work'], included: true);
      expect((await next(members)).single.id, 'work');
      await db.novelCollectionDao.setMembership(id, ['work'], included: false);
      expect(await next(members), isEmpty);
      await members.cancel();
    },
  );
}

Future<T> next<T>(StreamIterator<T> iterator) async {
  expect(await iterator.moveNext(), isTrue);
  return iterator.current;
}
