// 职责: 验证图鉴按作品隔离的读写、订阅、审阅记录和照片变更。
// 关联文件:
//   lib/shared/providers/item_providers.dart
//   lib/shared/services/item_commands.dart
//   lib/shared/services/item_queries.dart
//   lib/shared/services/working_overlay.dart

import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart'
    show AppDatabase, AssetsCompanion;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/remote_access_providers.dart';
import 'package:reveric/shared/services/item_queries.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/remote_access/reading.dart';
import 'package:reveric/shared/services/working_overlay.dart';

import '../../helpers/fake_remote_client.dart';
import '../../helpers/novel_write_fixture.dart';

void main() {
  final work = localWorkRef('work');
  const remote = (source: (sourceId: 'other'), workId: 'work');
  late AppDatabase app;
  late NovelContentDatabase db;
  late ProviderContainer container;
  late NovelContentDatabase otherDb;

  setUp(() async {
    app = AppDatabase.forTest(NativeDatabase.memory());
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    otherDb = NovelContentDatabase.forTest(NativeDatabase.memory());
    await app.novelDao.create(
      id: work.workId,
      title: 'work',
      description: '',
      contentDatabasePath: 'test',
    );
    container = ProviderContainer.test(
      overrides: [
        itemQueriesProvider(remote).overrideWith(
          (ref) async => _RemoteItems(
            LocalItemQueries(
              NovelContentService(otherDb, novelId: work.workId),
            ),
          ),
        ),
        remoteClientProvider(remote.source).overrideWithValue(
          FakeRemoteClient(
            streams: {
              remoteItems.name: (args) => LocalItemQueries(
                NovelContentService(otherDb, novelId: work.workId),
              ).watchItems(work, args['type'] as String),
            },
          ),
        ),
        appDatabaseProvider.overrideWithValue(app),
        novelContentDatabaseProvider('test').overrideWithValue(db),
        novelWriteServiceProvider.overrideWithValue(
          buildNovelWriteService(app),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await otherDb.close();
    await app.close();
  });

  test(
    'all item types share the same contract and keep distinct IDs',
    () async {
      final commands = await container
          .read(itemCommandsProvider(work).future)
          .timeout(const Duration(seconds: 5));
      final queries = await container.read(itemQueriesProvider(work).future);
      final ids = <String>{};
      for (final type in ['skill', 'item', 'faction', 'creature']) {
        final id = await commands.createItem(work, type: type, title: '同名');
        ids.add(id);
        expect((await queries.getItems(work, type)).single.id, id);
        await expectLater(
          commands.createItem(work, type: type, title: '同名'),
          throwsStateError,
        );
      }
      expect((await queries.getItemsByIds(work, ids)).length, 4);
      expect((await queries.findByTitle(work, 'skill', '同名'))?.id, ids.first);
      final target = (work: work, itemId: ids.first);
      final other = (work: localWorkRef('other'), itemId: ids.first);
      expect(() => commands.deleteItem(other), throwsStateError);
      expect(() => queries.getItem(other), throwsStateError);
      expect(
        () => commands.deleteItem((work: remote, itemId: ids.first)),
        throwsStateError,
      );
      await expectLater(
        container.read(itemCommandsProvider(remote).future),
        throwsStateError,
      );
      expect((await queries.getItem(target))!.type, 'skill');
    },
  );

  test(
    'origin replacement and external writes update distinct list subscriptions',
    () async {
      final commands = await container
          .read(itemCommandsProvider(work).future)
          .timeout(const Duration(seconds: 5));
      final id = await commands.createItem(work, type: 'item', title: '本机');
      final target = (work: work, itemId: id);
      final row = (await db.itemDao.getById(id))!;
      await otherDb.itemDao.upsert(row.copyWith(title: '另一来源'));
      final local = itemsProvider((work: work, type: 'item'));
      final other = itemsProvider((work: remote, type: 'item'));
      final emitted = Completer<void>();
      container.listen(local, (_, value) {
        if (value.value?.firstOrNull?.title == '外部更新' && !emitted.isCompleted) {
          emitted.complete();
        }
      });
      container.listen(other, (_, _) {});
      expect((await container.read(local.future)).single.title, '本机');
      expect((await container.read(other.future)).single.title, '另一来源');
      await commands.updateItem(target, title: const Optional.present('外部更新'));
      await emitted.future.timeout(const Duration(seconds: 3));
      expect((await container.read(other.future)).single.title, '另一来源');
      await commands.deleteItem(target);
      expect(await db.itemDao.getById(id), isNull);
      await expectLater(
        commands.updateItem(target, content: const Optional.present('late')),
        throwsStateError,
      );
    },
  );

  test(
    'partial saves, review history and photo mutations preserve unrelated changes',
    () async {
      final commands = await container
          .read(itemCommandsProvider(work).future)
          .timeout(const Duration(seconds: 5));
      for (final id in ['a', 'b', 'foreign']) {
        await app.assetDao.insertAsset(
          AssetsCompanion.insert(
            id: id,
            novelId: Value(
              id == 'foreign'
                  ? 'another'
                  : id == 'a'
                  ? 'work'
                  : null,
            ),
            type: 'image',
            purpose: 'upload',
            path: Value('images/$id.png'),
            content: const Value(ImageAssetContent(mimeType: 'image/png')),
          ),
        );
      }
      final id = await commands.createItem(
        work,
        type: 'item',
        title: '旧名',
        content: '原文',
        photoIds: ['a'],
      );
      final target = (work: work, itemId: id);
      await expectLater(
        commands.addPhotos(target, ['foreign']),
        throwsArgumentError,
      );
      await expectLater(
        commands.addPhotos(target, ['missing']),
        throwsArgumentError,
      );
      await commands.updateItem(
        target,
        status: const Optional.present('archived'),
      );
      await expectLater(
        commands.updateItem(target, status: const Optional.present('invalid')),
        throwsArgumentError,
      );
      await commands.renamePhoto(target, 'a', '正面');
      await commands.addPhotos(target, ['a', 'b']);
      final staged = await commands.saveItemChanges(
        target,
        category: const Optional.present('工具'),
        agent: (sessionId: 'session', turnId: 'turn', toolName: 'Write'),
      );
      expect(staged.single.sourceTurnId, 'turn');
      await commands.updateItem(target, title: const Optional.present('新名'));
      await commands.saveItemChanges(
        target,
        content: const Optional.present('新正文'),
      );
      final row = (await db.itemDao.getById(id))!;
      expect((row.title, row.content, row.category), ('新名', '新正文', '工具'));
      expect(row.status, 'archived');
      expect(row.photos!.map((photo) => photo.name), ['正面', '']);
      final changes = await db.workingChangeDao.getAll();
      expect(changes, hasLength(2));
      expect(
        changes.map((change) => change.status),
        everyElement(workingChangeStatusCommitted),
      );
      await commands.removePhoto(target, 'a');
      await expectLater(
        commands.saveItemChanges(
          target,
          title: const Optional.present('不应提交'),
          photos: const Optional.present([]),
          expectedPhotos: row.photos,
          agent: (sessionId: 'session', turnId: 'turn', toolName: 'Write'),
        ),
        throwsA(isA<WorkingOverlayConflictException>()),
      );
      final current = (await db.itemDao.getById(id))!;
      expect(current.title, '新名');
      expect(current.photos!.single.assetId, 'b');
    },
  );
}

/// 两个来源使用不同的内存库，只在测试装配处转换来源。
final class _RemoteItems implements ItemQueries {
  const _RemoteItems(this.local);

  final ItemQueries local;

  @override
  Stream<List<Item>> watchItems(WorkRef work, String type) =>
      local.watchItems(localWorkRef(work.workId), type);

  @override
  Future<List<Item>> getItems(WorkRef work, String type) =>
      local.getItems(localWorkRef(work.workId), type);

  @override
  Future<Item?> findByTitle(WorkRef work, String type, String title) =>
      local.findByTitle(localWorkRef(work.workId), type, title);

  @override
  Future<List<Item>> getItemsByIds(WorkRef work, Set<String> ids) =>
      local.getItemsByIds(localWorkRef(work.workId), ids);

  @override
  Future<Item?> getItem(ItemRef target) => local.getItem((
    work: localWorkRef(target.work.workId),
    itemId: target.itemId,
  ));
}
