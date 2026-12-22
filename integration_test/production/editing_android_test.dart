// 职责: 验证移动端应用内的 FFmpeg 能导入、预览并合成 H.264/AAC 剪辑。
// 关联文件:
//   lib/shared/services/production/runtime.dart
//   lib/shared/services/editing/render_service.dart
//   lib/mobile/features/editing/page.dart
// 遵循的 Rules:
//   .agents/rules/testing.md

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_scene/scene.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/asset_purpose.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/models/director/presets.dart';
import 'package:reveric/shared/models/editing/document.dart';
import 'package:reveric/shared/services/director/commands.dart';
import 'package:reveric/shared/services/editing/commands.dart';
import 'package:reveric/shared/services/editing/render_service.dart';
import 'package:reveric/shared/services/editing/service.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/production/playback_service.dart';
import 'package:reveric/shared/services/production/staging_export_orchestrator.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/utils/storage_paths.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Mobile imports, plays and exports a trimmed timeline',
    (tester) async {
      await tester.runAsync(() async {
        await RevericPaths.initialize();
        final directory = await Directory.systemTemp.createTemp(
          'editing_mobile_',
        );
        final app = AppDatabase.forTest(NativeDatabase.memory());
        final database = NovelContentDatabase.forTest(NativeDatabase.memory());
        final runner = FfmpegRunner();
        final media = MediaService(runner);
        final projects = EditingService(
          database,
          MediaLibraryService(app, media, directory),
        );
        final renderer = EditingRenderService(projects, runner);
        final playback = PlaybackService();
        EncodedMedia? preview;
        EncodedMedia? output;
        try {
          final sourceFile = File('${directory.path}/source.mp4');
          await runner.execute(
            [
              '-y',
              '-f',
              'lavfi',
              '-i',
              'color=c=red:s=64x48:r=24:d=1',
              '-f',
              'lavfi',
              '-i',
              'sine=frequency=440:duration=1',
              '-c:v',
              'libx264',
              '-pix_fmt',
              'yuv420p',
              '-c:a',
              'aac',
              '-shortest',
              sourceFile.path,
            ],
            probe: false,
            cancellation: MediaCancellation(),
          );
          final asset = await projects.library.importFile(
            sourceFile,
            name: 'source.mp4',
            novelId: 'mobile-editing-test',
            purpose: AssetPurpose.editing_upload,
            cancellation: MediaCancellation(),
          );
          final source = await projects.source(asset.id);
          final empty = EditingDocument.empty('16:9');
          final clip = EditingService.clipFor(source, empty.mainTrack);
          final timeline = EditingCommands.trim(
            EditingCommands.insertMain(empty, clip, 0),
            clip.id,
            0,
            12,
          );
          preview = await renderer.render(
            timeline,
            preview: true,
            cancellation: MediaCancellation(),
            progress: (_, _) {},
          );
          await playback.open(owner: 'editing', path: preview.file.path);
          expect(playback.player.value.isInitialized, isTrue);
          await playback.player.seekTo(const Duration(milliseconds: 250));
          expect(
            playback.player.value.duration.inMilliseconds,
            closeTo(500, 50),
          );
          await playback.player.play();
          var position = Duration.zero;
          for (var check = 0; check < 20; check++) {
            position = await playback.player.position ?? Duration.zero;
            if (position > const Duration(milliseconds: 300)) {
              break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
          expect(position.inMilliseconds, greaterThan(300));
          await playback.release('editing');
          output = await renderer.render(
            timeline,
            resolution: '480p',
            cancellation: MediaCancellation(),
            progress: (_, _) {},
          );
          expect(output.info.videoCodec, 'h264');
          expect(output.info.audioCodec, 'aac');
          expect(output.info.frameCount, 12);
        } finally {
          await playback.dispose();
          await preview?.dispose();
          await output?.dispose();
          await renderer.dispose();
          await database.close();
          await app.close();
          await directory.delete(recursive: true);
        }
      });
    },
    skip: !Platform.isAndroid && !Platform.isIOS,
    timeout: const Timeout(Duration(minutes: 3)),
  );
  testWidgets(
    'Mobile director publishes GPU still and preview to the editing library',
    (tester) async {
      await tester.runAsync(() async {
        await RevericPaths.initialize();
        await Scene.initializeStaticResources();
        final directory = await Directory.systemTemp.createTemp(
          'director_mobile_',
        );
        final app = AppDatabase.forTest(NativeDatabase.memory());
        final database = NovelContentDatabase.forTest(NativeDatabase.memory());
        final runner = FfmpegRunner();
        final library = MediaLibraryService(
          app,
          MediaService(runner),
          directory,
        );
        final projects = EditingService(database, library);
        final renderer = EditingRenderService(projects, runner);
        final storyboard = StoryboardService(
          database,
          contentKind: contentKindCanvas,
        );
        final novelId =
            'mobile-director-${directory.uri.pathSegments.where((part) => part.isNotEmpty).last}';
        final canvas = ProductionCanvasService(storyboard, library, novelId);
        final history = CommandHistory(DirectorDocument.blank('Director shot'));
        EncodedMedia? output;
        try {
          await ScreenplayService(database).createCanvasStructure();
          final entry = await canvas.ensureCanvas('');
          final node = await canvas.addDirector(entry.id, 'Director shot');
          history.addObject(actorGeometries.first, 'Performer');
          final document = history.document.mutate((json) {
            json['duration_frames'] = DirectorDocument.minFrames;
            json['output']['width'] = 320;
            json['output']['height'] = 180;
          });
          await database.screenplayDao.saveStaging(
            node.stagingId!,
            document.toJson(),
            title: document.title,
            savedAt: DateTime.now(),
          );
          final still = await StagingExportOrchestrator().run(
            canvas: canvas,
            directorNodeId: node.id,
            still: true,
          );
          final preview = await StagingExportOrchestrator().run(
            canvas: canvas,
            directorNodeId: node.id,
            still: false,
          );
          expect((await canvas.currentMediaAsset(still.id)).type, 'image');
          final asset = await canvas.currentMediaAsset(preview.id);
          expect(asset.type, 'video');
          final probe = await library.probePath(asset.path!);
          expect(
            (probe.width, probe.height, probe.frameCount),
            (320, 180, DirectorDocument.minFrames),
          );
          final source = await projects.source(asset.id);
          final editing = EditingDocument.empty('16:9');
          final clip = EditingService.clipFor(source, editing.mainTrack);
          output = await renderer.render(
            EditingCommands.insertMain(editing, clip, 0),
            resolution: '480p',
            cancellation: MediaCancellation(),
            progress: (_, _) {},
          );
          expect(output.info.videoCodec, 'h264');
          expect(output.info.frameCount, DirectorDocument.minFrames);
          expect(await canvas.stagingOutputs(node.id), hasLength(2));
        } finally {
          history.dispose();
          await output?.dispose();
          await renderer.dispose();
          await database.close();
          await app.close();
          await directory.delete(recursive: true);
        }
      });
    },
    skip: !Platform.isAndroid && !Platform.isIOS,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
