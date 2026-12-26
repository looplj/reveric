// 职责: 验证剧集创建、画布剪辑节点及采用素材导入的业务边界。
// 关联文件:
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/screenplay_service.dart
//   lib/shared/database/novel_content_daos/editing_dao.dart
import 'dart:io';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/editing/document.dart';
import 'package:reveric/shared/services/editing/service.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/services/screenplay_service.dart';

class _AdoptedSources extends EditingService {
  _AdoptedSources(super.database, super.library);
  @override
  Future<EditingSource> source(
    String assetId, {
    MediaCancellation? cancellation,
  }) async => EditingSource(
    assetId: assetId,
    mediaType: 'video',
    durationUs: 1000000,
    hasAudio: true,
  );
}

void main() {
  late NovelContentDatabase db;
  late ScreenplayService service;
  setUp(() {
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    service = ScreenplayService(db);
  });
  tearDown(() => db.close());
  test(
    'episodes start without edits and users add independent canvas timelines',
    () async {
      final app = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(app.close);
      await app.novelDao.create(
        id: 'work',
        title: 'Script',
        description: '',
        contentKind: contentKindScreenplay,
        contentDatabasePath: db.filePath,
      );
      final library = MediaLibraryService(
        app,
        MediaService(FfmpegRunner()),
        Directory.systemTemp,
      );
      final production = ProductionCanvasService(
        StoryboardService(db),
        library,
        'work',
      );
      final projects = EditingService(db, library, novelId: 'work');
      final first = await service.createInitialStructure();
      final second = await service.createEpisode(
        seasonId: first.seasonId,
        title: 'Second',
      );
      final root = (await db.screenplayDao.getRoot())!;
      final otherSeason = await service.createSeason(screenplayId: root.id);
      final board = await production.ensureCanvas(first.episodeId);
      final otherBoard = await production.ensureCanvas(second);
      expect(await db.editingDao.list(), isEmpty);
      expect(
        (await db.screenplayDao.getEpisode(otherSeason.episodeId))!.canvasId,
        isNull,
      );

      final horizontal = await production.addEditing(
        board.id,
        title: 'Main',
        ratio: '16:9',
      );
      final vertical = await production.addEditing(
        board.id,
        title: 'Vertical',
        ratio: '9:16',
      );
      final other = await production.addEditing(otherBoard.id, title: 'Second');
      expect({
        horizontal.editingId,
        vertical.editingId,
        other.editingId,
      }, hasLength(3));
      expect(
        (await production.requireEditingNode(vertical.id)).document.ratio,
        '9:16',
      );
      expect(await projects.canvasForEditing(vertical.editingId!), board.id);
      expect(await projects.canvasForEditing(other.editingId!), otherBoard.id);
      expect(
        (await db.canvasDao.getNodesByCanvas(board.id)).map((node) => node.id),
        unorderedEquals([horizontal.id, vertical.id]),
      );
    },
  );

  test(
    'adopted imports freeze the asset and record production clip provenance',
    () async {
      final app = AppDatabase.forTest(NativeDatabase.memory());
      final projects = _AdoptedSources(
        db,
        MediaLibraryService(
          app,
          MediaService(FfmpegRunner()),
          Directory.systemTemp,
        ),
      );
      try {
        await db
            .into(db.productionClips)
            .insert(
              ProductionClipsCompanion.insert(
                id: 'adopted-shot',
                episodeId: 'episode',
                kind: 'video',
                sceneId: const Value('scene'),
                adoptedAssetId: const Value('adopted-asset'),
                title: const Value('Shot title'),
              ),
            );
        await db
            .into(db.productionClips)
            .insert(
              ProductionClipsCompanion.insert(
                id: 'pending-shot',
                episodeId: 'episode',
                kind: 'video',
                sceneId: const Value('scene'),
              ),
            );
        final (doc, skipped) = await projects.fromAdopted('episode', '9:16');
        expect(skipped, ['pending-shot']);
        expect(doc.mainClips.single.origin!.toJson(), {
          'type': 'production_clip',
          'id': 'adopted-shot',
        });
        expect(doc.mainClips.single.media!.source.assetId, 'adopted-asset');
        expect(doc.mainClips.single.name, 'Shot title');
      } finally {
        await app.close();
      }
    },
  );
}
