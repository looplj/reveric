// 职责: 验证剪辑会话隔离与复用、持久化、修订竞争、保存失败保留修改及历史素材备份。
// 关联文件:
//   lib/shared/services/editing/service.dart
//   lib/shared/services/editing/session.dart
//   lib/shared/providers/editing.dart
//   lib/shared/services/production/backup_media.dart
//   test/helpers/backup_fixture.dart
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/editing.dart';
import 'package:reveric/shared/services/editing/commands.dart';
import 'package:reveric/shared/models/editing/document.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/database/type_converters.dart';
import 'package:reveric/shared/services/editing/service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/production/backup_media.dart';
import 'package:reveric/shared/services/editing/session.dart';
import '../../../helpers/backup_fixture.dart';
import 'commands_cases.dart' show fixture;

void main() {
  test(
    'project identity isolates sources and works, and reuses a loaded timeline',
    () async {
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      final app = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      addTearDown(app.close);
      final library = MediaLibraryService(
        app,
        MediaService(FfmpegRunner()),
        Directory.systemTemp,
      );
      final local = EditingService(db, library, novelId: 'work');
      final other = EditingService(db, library, novelId: 'other');
      await db.editingDao.create('cut', 'Local', EditingDocument.empty('16:9'));
      final saved = await local.read('cut');
      const work = (source: (sourceId: 'test'), workId: 'work');
      final substitute = _Projects(work, saved.copyWith(title: 'Test'));
      final container = ProviderContainer.test(
        retry: (_, _) => null,
        overrides: [
          editingProjectsProvider(work).overrideWith((ref) async => substitute),
        ],
      );
      final sessions = container.read(editingSessionsProvider);
      final projects = await container.read(
        editingProjectsProvider(work).future,
      );
      final session = sessions.get(projects, 'cut');
      await session.load(substitute.row);
      session.commit(
        EditingCommands.addText(session.document!, 'T1', 0, 'Opening'),
      );
      await session.flush();
      expect(substitute.reads, 0);
      expect(substitute.row.document.clips, hasLength(1));
      expect(substitute.row.revision, 1);
      final here = sessions.get(local, 'cut');
      await here.load();
      expect(here.title, 'Local');
      expect(here.canUndo, isFalse);
      expect(here.document!.clips, isEmpty);
      expect(sessions.get(other, 'cut'), isNot(same(here)));
      expect(sessions.get(projects, 'cut'), same(session));
      await session.travel(1, redo: false);
      expect(substitute.row.document.clips, isEmpty);
      expect(substitute.row.revision, 2);
      expect((await local.read('cut')).revision, 0);
      await expectLater(
        container.read(localEditingServiceProvider(work).future),
        throwsStateError,
      );
    },
  );

  test(
    'reopening a work retains undo on the new handle and adopts external revisions',
    () async {
      final dir = await Directory.systemTemp.createTemp('editing-rebind-');
      final file = File('${dir.path}/content.sqlite');
      final app = AppDatabase.forTest(NativeDatabase.memory());
      final library = MediaLibraryService(
        app,
        MediaService(FfmpegRunner()),
        dir,
      );
      final sessions = ProviderContainer.test().read(editingSessionsProvider);
      var db = NovelContentDatabase.forTest(NativeDatabase(file));
      try {
        await db.editingDao.create(
          'cut',
          'Local',
          EditingDocument.empty('16:9'),
        );
        final editor = sessions.get(
          EditingService(db, library, novelId: 'work'),
          'cut',
        );
        await editor.load();
        editor.commit(EditingCommands.addAudioTrack(editor.document!));
        await editor.flush();
        await db.close();
        db = NovelContentDatabase.forTest(NativeDatabase(file));
        final projects = EditingService(db, library, novelId: 'work');
        final reopened = sessions.get(projects, 'cut');
        await reopened.load();
        expect(reopened, same(editor));
        await reopened.travel(1, redo: false);
        expect((await projects.read('cut')).revision, 2);
        await db.editingDao.save(
          'cut',
          expectedRevision: 2,
          title: 'Renamed on canvas',
        );
        await reopened.load();
        expect(reopened.title, 'Renamed on canvas');
        expect(reopened.revision, 3);
        expect(reopened.canRedo, isFalse);
      } finally {
        await db.close();
        await app.close();
        await dir.delete(recursive: true);
      }
    },
  );

  test(
    'editing projects survive reopening and revision compare rejects stale writes',
    () async {
      final dir = await Directory.systemTemp.createTemp('editing-persistence-');
      final file = File('${dir.path}/content.sqlite');
      var db = NovelContentDatabase.forTest(NativeDatabase(file));
      final app = AppDatabase.forTest(NativeDatabase.memory());
      final library = MediaLibraryService(
        app,
        MediaService(FfmpegRunner()),
        dir,
      );
      try {
        final service = EditingService(db, library);
        const editingId = 'editing';
        await db.editingDao.create(
          editingId,
          'Original',
          EditingDocument.empty('16:9'),
        );
        expect(await service.save(editingId, fixture(), 0), 1);
        await expectLater(
          service.save(editingId, fixture(), 0),
          throwsA(isA<EditingConflict>()),
        );
        await db.close();
        db = NovelContentDatabase.forTest(NativeDatabase(file));
        final reopened = await EditingService(db, library).load(editingId);
        expect(reopened.$1.toJson(), fixture().toJson());
        expect(reopened.$2, 1);
        final cols = await db
            .customSelect(
              "SELECT typeof(document) AS doc, typeof(revision) AS revision FROM video_editings",
            )
            .getSingle();
        expect(cols.read<String>('doc'), 'text');
        expect(cols.read<String>('revision'), 'integer');
        expect(
          (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
            'user_version',
          ),
          db.schemaVersion,
        );
      } finally {
        await db.close();
        await app.close();
        await dir.delete(recursive: true);
      }
    },
  );
  test(
    'autosave is serialized, failed revision preserves local edits, undo is saved',
    () async {
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      final app = AppDatabase.forTest(NativeDatabase.memory());
      final dir = await Directory.systemTemp.createTemp('editing-session-');
      final service = EditingService(
        db,
        MediaLibraryService(app, MediaService(FfmpegRunner()), dir),
      );
      final session = EditingSession(service, 'episode');
      try {
        await db.customStatement(
          "INSERT INTO screenplay_episodes(id,screenplay_id,season_id,episode_number,created_at,updated_at) VALUES('episode','script','season',1,100,200)",
        );
        await db.editingDao.create('episode', 'Independent', fixture());
        await session.load();
        session.commit(fixture());
        await session.flush();
        final saved = session.document;
        session.commit(fixture().copyWith(ratio: '9:16'));
        await session.flush();
        session.undo();
        await session.flush();
        expect((await service.load('episode')).$1.ratio, '16:9');
        expect(session.document, same(saved));
        await service.save(
          'episode',
          fixture().copyWith(ratio: '1:1'),
          session.revision,
        );
        session.commit(fixture().copyWith(ratio: '4:3'));
        await expectLater(session.flush(), throwsA(isA<EditingConflict>()));
        expect(session.dirty, isTrue);
        expect(session.document!.ratio, '4:3');
        expect((await service.load('episode')).$1.ratio, '1:1');
        await session.reload();
        expect(session.document!.ratio, '1:1');
        expect(session.dirty, isFalse);
      } finally {
        session.dispose();
        await db.close();
        await app.close();
        await dir.delete(recursive: true);
      }
    },
  );
  test(
    'backup includes fixed historical file from its asset even without current adoption',
    () async {
      final dir = await Directory.systemTemp.createTemp('editing-backup-');
      final schemas = await BackupDatabases.create();
      final main = schemas.writeMain('${dir.path}/reveric.sqlite');
      insertBackupRow(main, 'assets', {
        'id': 'media/video.mp4',
        'type': 'video',
        'purpose': 'reference',
        'path': 'file_workspaces/shared/videos/video.mp4',
      });
      main.close();
      final content = schemas.writeContent('${dir.path}/content.sqlite');
      insertBackupRow(content, 'video_editings', {
        'id': 'editing',
        'title': 'Editing',
        'deleted_at': 123,
        'document': const EditingDocumentConverter().toSql(fixture()),
      });
      content.close();
      try {
        final backup = collectSelectedMedia(backup: dir, novelIds: {'novel'});
        expect(
          backup.rows['assets']!.map((row) => row['id']),
          contains('media/video.mp4'),
        );
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );
}

class _Projects extends Fake implements EditingProjects {
  _Projects(this.work, this.row);

  @override
  final WorkRef work;
  VideoEditingRow row;
  int reads = 0;

  @override
  Future<VideoEditingRow> read(String editingId) async {
    reads++;
    return row;
  }

  @override
  Future<void> verify(EditingDocument doc, MediaCancellation token) async {}

  @override
  Future<int> save(
    String editingId,
    EditingDocument document,
    int expectedRevision, {
    Optional<String> title = const Optional.absent(),
  }) async {
    expect(editingId, row.id);
    expect(expectedRevision, row.revision);
    row = row.copyWith(
      title: title.orElse(row.title),
      document: document,
      revision: expectedRevision + 1,
    );
    return row.revision;
  }
}
