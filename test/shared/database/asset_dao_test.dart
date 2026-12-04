// 职责: 验证图片 DAO 与其他媒体资产隔离。
// 关联文件:
//   lib/shared/database/daos/asset_dao.dart
//   lib/shared/database/daos/image_asset_dao.dart
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/daos/asset_dao.dart';
import 'package:reveric/shared/models/production/asset_content.dart';

void main() {
  test('image DAO excludes non-image IDs, hashes and list entries', () async {
    final db = AppDatabase.forTest(NativeDatabase.memory());
    try {
      await db.assetDao.insertAsset(
        AssetsCompanion.insert(
          id: 'video',
          type: 'video',
          purpose: 'general',
          path: const Value('video.mp4'),
          content: const Value(VideoAssetContent(mimeType: 'video/mp4')),
          sha256: const Value('same'),
        ),
      );
      expect(await db.imageAssetDao.getAsset('video'), isNull);
      expect(await db.imageAssetDao.watchAssets().first, isEmpty);
      expect(
        (await db.assetDao.watchAssets(type: 'video').first).single.id,
        'video',
      );
      await expectLater(
        db.assetDao.insertAsset(
          AssetsCompanion.insert(
            id: 'invalid',
            type: 'audio',
            purpose: 'cover',
            batchId: const Value('batch'),
            path: const Value('audio.wav'),
            content: const Value(AudioAssetContent(mimeType: 'audio/wav')),
          ),
        ),
        throwsArgumentError,
      );
      await expectLater(
        db.assetDao.insertAsset(
          AssetsCompanion.insert(id: 'empty', type: 'image', purpose: 'cover'),
        ),
        throwsArgumentError,
      );
    } finally {
      await db.close();
    }
  });

  test('latest image is the newest live image owned by the work', () async {
    final db = AppDatabase.forTest(NativeDatabase.memory());
    try {
      Future<void> insert(
        String id, {
        String type = 'image',
        String? novelId = 'work',
        required DateTime at,
      }) => db.assetDao.insertAsset(
        AssetsCompanion.insert(
          id: id,
          type: type,
          purpose: 'production.generated',
          novelId: Value(novelId),
          path: Value('file_workspaces/work/$id'),
          content: Value(
            type == 'image'
                ? const ImageAssetContent(mimeType: 'image/png')
                : const VideoAssetContent(mimeType: 'video/mp4'),
          ),
          createdAt: Value(at),
        ),
      );
      final base = DateTime(2026);
      expect(await db.assetDao.watchLatestImage('work').first, isNull);
      await insert('old', at: base);
      await insert('newest', at: base.add(const Duration(minutes: 1)));
      await insert(
        'video',
        type: 'video',
        at: base.add(const Duration(minutes: 2)),
      );
      await insert(
        'shared',
        novelId: null,
        at: base.add(const Duration(minutes: 3)),
      );
      expect((await db.assetDao.watchLatestImage('work').first)?.id, 'newest');
      await db.assetDao.softDeleteAsset('newest');
      expect((await db.assetDao.watchLatestImage('work').first)?.id, 'old');
    } finally {
      await db.close();
    }
  });

  test(
    'watchFilteredAssets, watchAssetCount, findByHash and uniqueName support filters, pagination and global shared assets',
    () async {
      final db = AppDatabase.forTest(NativeDatabase.memory());
      try {
        final base = DateTime(2026, 6, 1);
        await db.assetDao.insertAsset(
          AssetsCompanion.insert(
            id: 'a1',
            type: 'image',
            name: const Value('hero_poster.png'),
            novelId: const Value('work_a'),
            purpose: 'production.generated',
            path: const Value('file_workspaces/work_a/images/a1.png'),
            sha256: const Value('hash_a1'),
            inLibrary: const Value(true),
            favorite: const Value(true),
            content: const Value(
              ImageAssetContent(
                mimeType: 'image/png',
                width: 1024,
                height: 1024,
                generation: AssetGeneration(
                  prompt: 'cyberpunk skyline neon rain',
                  model: 'flux',
                ),
              ),
            ),
            createdAt: Value(base),
          ),
        );
        await db.assetDao.insertAsset(
          AssetsCompanion.insert(
            id: 'a2',
            type: 'video',
            name: const Value('opening_shot.mp4'),
            novelId: const Value('work_a'),
            purpose: 'production.generated',
            path: const Value('file_workspaces/work_a/videos/a2.mp4'),
            sha256: const Value('hash_a2'),
            inLibrary: const Value(false),
            content: const Value(
              VideoAssetContent(mimeType: 'video/mp4', durationMs: 5000),
            ),
            createdAt: Value(base.add(const Duration(minutes: 1))),
          ),
        );
        await db.assetDao.insertAsset(
          AssetsCompanion.insert(
            id: 'b1',
            type: 'audio',
            name: const Value('bgm_theme.mp3'),
            novelId: const Value(null),
            purpose: 'library.general',
            path: const Value('file_workspaces/shared/audio/b1.mp3'),
            sha256: const Value('hash_shared'),
            inLibrary: const Value(true),
            content: const Value(
              AudioAssetContent(mimeType: 'audio/mpeg', durationMs: 12000),
            ),
            createdAt: Value(base.add(const Duration(minutes: 2))),
          ),
        );

        // 全局查询包含全部类型和未入库产出
        const allFilter = AssetQueryFilter();
        expect(await db.assetDao.watchAssetCount(allFilter).first, 3);
        final page1 = await db.assetDao.queryFilteredPage(
          allFilter,
          limit: 2,
          offset: 0,
        );
        expect(page1.map((e) => e.id).toList(), ['b1', 'a2']);
        final page2 = await db.assetDao.queryFilteredPage(
          allFilter,
          limit: 2,
          offset: 2,
        );
        expect(page2.map((e) => e.id).toList(), ['a1']);

        // 仅作品 vs 作品+共享 vs 仅共享
        final workOnly = await db.assetDao
            .watchFilteredAssets(
              const AssetQueryFilter(novelId: 'work_a', includeShared: false),
              limit: 20,
            )
            .first;
        expect(workOnly.map((e) => e.id).toList(), ['a2', 'a1']);

        final workWithShared = await db.assetDao
            .watchFilteredAssets(
              const AssetQueryFilter(novelId: 'work_a', includeShared: true),
              limit: 20,
            )
            .first;
        expect(workWithShared.map((e) => e.id).toList(), ['b1', 'a2', 'a1']);

        final sharedOnly = await db.assetDao
            .watchFilteredAssets(
              const AssetQueryFilter(sharedOnly: true),
              limit: 20,
            )
            .first;
        expect(sharedOnly.map((e) => e.id).toList(), ['b1']);

        // 类型 + 状态 + 提示词搜索
        final inLib = await db.assetDao
            .watchFilteredAssets(
              const AssetQueryFilter(inLibraryOnly: true),
              limit: 20,
            )
            .first;
        expect(inLib.map((e) => e.id).toList(), ['b1', 'a1']);

        final favs = await db.assetDao
            .watchFilteredAssets(
              const AssetQueryFilter(favoriteOnly: true),
              limit: 20,
            )
            .first;
        expect(favs.map((e) => e.id).toList(), ['a1']);

        final byPrompt = await db.assetDao
            .watchFilteredAssets(
              const AssetQueryFilter(searchQuery: 'NEON rain'),
              limit: 20,
            )
            .first;
        expect(byPrompt.map((e) => e.id).toList(), ['a1']);

        // 全局共享资产去重与重名递增（novelId == null）
        final sharedFound = await db.assetDao.findByHash(
          'hash_shared',
          'audio',
          null,
        );
        expect(sharedFound?.id, 'b1');
        expect(
          await db.assetDao.uniqueName(null, 'audio', 'bgm_theme.mp3'),
          'bgm_theme (2).mp3',
        );

        // 软删除后计数与列表同步排除
        await db.assetDao.softDeleteAsset('a2');
        expect(await db.assetDao.watchAssetCount(allFilter).first, 2);
      } finally {
        await db.close();
      }
    },
  );
}
