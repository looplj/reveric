// 职责: 验证素材库的来源隔离、共享可见性与按 ID 更新。
// 关联文件:
//   lib/shared/services/production/asset_queries.dart
//   lib/shared/services/production/asset_commands.dart
//   lib/shared/providers/production_media.dart

import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderException;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'package:reveric/shared/models/production/library_asset.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/production_media.dart';
import 'package:reveric/shared/services/production/asset_queries.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/utils/storage_paths.dart';

void main() {
  const otherSource = (sourceId: 'other');
  const work = (source: localSource, workId: 'work');
  const otherWork = (source: otherSource, workId: 'work');
  const asset = (source: localSource, assetId: 'same');
  const other = (source: otherSource, assetId: 'same');
  late Directory root;
  late AppDatabase db;
  late AppDatabase secondary;
  late ProviderContainer container;

  Future<void> seed(
    AppDatabase database,
    String id,
    String? owner,
    String name,
  ) => database.assetDao.insertAsset(
    AssetsCompanion.insert(
      id: id,
      novelId: Value(owner),
      name: Value(name),
      type: 'image',
      purpose: 'production.upload',
      path: Value(RevericPaths.mediaPath(owner, 'image', '$id.png')),
      content: const Value(ImageAssetContent(mimeType: 'image/png')),
      sha256: Value(name),
    ),
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('asset_access_');
    db = AppDatabase.forTest(NativeDatabase.memory());
    secondary = AppDatabase.forTest(NativeDatabase.memory());
    await db.novelDao.create(id: work.workId, title: 'Work', description: '');
    await seed(db, 'same', 'work', 'Local');
    await seed(db, 'shared', null, 'Shared');
    await seed(db, 'foreign', 'another', 'Foreign');
    await seed(secondary, 'same', 'work', 'Other');
    container = ProviderContainer(
      overrides: [
        assetQueriesProvider(
          localSource,
        ).overrideWithValue(LocalAssetQueries(db)),
        assetQueriesProvider(
          otherSource,
        ).overrideWithValue(LocalAssetQueries(secondary, source: otherSource)),
        mediaLibraryServiceProvider.overrideWithValue(
          MediaLibraryService(db, MediaService(FfmpegRunner()), root),
        ),
      ],
    );
  });
  tearDown(() async {
    container.dispose();
    await db.close();
    await secondary.close();
    await root.delete(recursive: true);
  });

  test('identical asset IDs stay in the selected source and work', () async {
    final local = container.listen(mediaAssetsProvider(work), (_, _) {});
    final remote = container.listen(mediaAssetsProvider(otherWork), (_, _) {});
    await container.read(mediaAssetsProvider(work).future);
    await container.read(mediaAssetsProvider(otherWork).future);
    expect(
      local.read().requireValue.map((a) => a.name),
      unorderedEquals(['Local', 'Shared']),
    );
    expect(remote.read().requireValue.single.name, 'Other');
    expect(remote.read().requireValue.single.ref, other);
    final queries = container.read(assetQueriesProvider(localSource));
    expect(() => queries.watchAsset(other), throwsStateError);
    expect(
      () => queries.watchAvailable(localSource, work: otherWork),
      throwsStateError,
    );
    expect(await LocalWorkAssets(db, work).get('foreign'), isNull);
    expect((await LocalWorkAssets(db, work).get('shared'))?.id, 'shared');
    expect(
      () => container.read(assetCommandsProvider(otherSource)),
      throwsA(
        isA<ProviderException>().having(
          (error) => error.exception,
          'cause',
          isA<StateError>(),
        ),
      ),
    );
    final commands = container.read(assetCommandsProvider(localSource));
    expect(() => commands.delete(other, ownerId: 'work'), throwsStateError);
    await expectLater(
      commands.share(asset, owner: otherWork),
      throwsStateError,
    );
    expect(await db.assetDao.getAsset('same'), isNotNull);
  });

  test(
    'partial writes survive without a listener, respect ownership and publish soft deletion',
    () async {
      final commands = container.read(assetCommandsProvider(localSource));
      final subscription = container.listen(
        libraryAssetProvider(asset),
        (_, _) {},
      );
      final first = (await container.read(libraryAssetProvider(asset).future))!;
      final saved = commands.update(
        asset,
        ownerId: 'work',
        favorite: const Optional.present(true),
      );
      await container.pump();
      await saved;
      await commands.update(
        asset,
        ownerId: 'work',
        inLibrary: const Optional.present(true),
      );
      final queries = LocalAssetQueries(db);
      const filter = AssetQueryFilter(
        novelId: 'work',
        inLibraryOnly: true,
        favoriteOnly: true,
      );
      expect(await queries.watchCount(localSource, filter).first, 1);
      final current =
          (await queries.watchPage(localSource, filter, limit: 1).first).single;
      expect(current.resource, first.resource);
      await expectLater(
        commands.delete(asset, ownerId: 'another'),
        throwsA(isA<MediaException>()),
      );
      await commands.delete(asset, ownerId: 'work');
      expect(await queries.watchCount(localSource, filter).first, 0);
      await container.pump();
      expect(subscription.read().requireValue, isNull);
    },
  );

  test(
    'sharing validates ownership before enrolment and preserves identity when moving',
    () async {
      final commands = container.read(assetCommandsProvider(localSource));
      final queries = LocalAssetQueries(db);
      final before = (await queries.watchAsset(asset).first)!;
      final sourceFile = File(
        p.join(root.path, (await db.assetDao.getAsset('same'))!.path!),
      );
      await sourceFile.parent.create(recursive: true);
      await sourceFile.writeAsBytes([1, 2, 3]);
      await expectLater(
        commands.share(
          asset,
          owner: localWorkRef('another'),
          addToLibrary: true,
        ),
        throwsA(isA<MediaException>()),
      );
      await expectLater(
        commands.share(asset, owner: work),
        throwsA(isA<MediaException>()),
      );
      expect((await db.assetDao.getAsset('same'))!.inLibrary, isFalse);
      final after = await commands.share(
        asset,
        owner: work,
        addToLibrary: true,
      );
      expect(after.ref, before.ref);
      expect(after.novelId, isNull);
      expect(after.resource, isNot(before.resource));
      expect(after.inLibrary, isTrue);
      await expectLater(
        commands.update(
          asset,
          ownerId: 'work',
          favorite: const Optional.present(true),
        ),
        throwsA(isA<MediaException>()),
      );
      final exported = File(p.join(root.path, '导出.png'));
      await commands.exportMedia(asset, destination: exported.path);
      expect(await exported.readAsBytes(), [1, 2, 3]);
    },
  );
}
