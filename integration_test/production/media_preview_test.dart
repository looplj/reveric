// 职责: 在桌面宿主验证无音轨视频的预览、播放、定位、帧复制和重新打开。
// 关联文件:
//   lib/desktop/features/asset/media_preview.dart
//   lib/shared/widgets/production/playback_controls.dart
//   lib/shared/services/production/playback_service.dart
//   lib/shared/utils/image_clipboard.dart
//   test/desktop/director/harness.dart

import 'dart:async';
import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:super_clipboard/super_clipboard.dart' as clip;
// ignore: depend_on_referenced_packages
import 'package:super_native_extensions/raw_clipboard.dart' as raw;
import 'package:video_player/video_player.dart';
import 'package:window_manager/window_manager.dart';
import 'package:reveric/desktop/features/asset/media_preview.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/logger/startup_failure_reporter.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/production_media.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/production/playback_service.dart';

import '../../test/desktop/director/harness.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => binding.platformDispatcher.semanticsEnabledTestValue = false);
  tearDown(binding.platformDispatcher.clearSemanticsEnabledTestValue);
  setUp(() => rootBundle.clear());
  setUpAll(() async {
    await initializeDirectorTest();
    // The test bypasses app startup, which normally shows the native window.
    await windowManager.ensureInitialized();
    await windowManager.show();
    await windowManager.focus();
  });

  testWidgets(
    'silent video copies pixels and attaches the same frame with its position',
    (tester) async {
      final directory = await Directory.systemTemp.createTemp('media_preview_');
      final db = AppDatabase.forTest(NativeDatabase.memory());
      final playback = PlaybackService(
        // The intentional timeout must stay out of application diagnostics.
        reporter: UnhandledErrorReporter(
          createReporter: () =>
              StartupFailureReporter(getEnabled: () async => false),
        ),
      );
      final runner = FfmpegRunner();
      final media = MediaService(runner);
      final clipboard = _Clipboard();
      (String, XFile)? attached;
      var reject = true;
      const assetPath = 'file_workspaces/preview/media/silent.mp4';
      final file = File('${directory.path}/$assetPath');
      await file.parent.create(recursive: true);
      await runner.execute(
        [
          '-f',
          'lavfi',
          '-i',
          'color=c=blue:s=160x90:r=30:d=0.8',
          '-f',
          'lavfi',
          '-i',
          'color=c=red:s=160x90:r=30:d=2',
          '-filter_complex',
          '[0:v][1:v]concat=n=2:v=1:a=0',
          '-c:v',
          'libx264',
          '-pix_fmt',
          'yuv420p',
          '-output_ts_offset',
          '2',
          file.path,
        ],
        probe: false,
        cancellation: MediaCancellation(),
      );
      final info = await media.probe(file.path);
      expect(
        info.hasAudio,
        false,
        reason: 'Exercise a video-only director output',
      );
      final asset = localAssetRef('silent-video');
      try {
        await db.assetDao.insertAsset(
          AssetsCompanion.insert(
            id: asset.assetId,
            novelId: const Value('preview'),
            type: 'video',
            name: const Value('双人对话 · 机位 A · MP4'),
            purpose: 'general',
            source: const Value('director'),
            path: const Value(assetPath),
            content: const Value(VideoAssetContent(mimeType: 'video/mp4')),
          ),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              playbackServiceProvider.overrideWithValue(playback),
              mediaLibraryServiceProvider.overrideWithValue(
                MediaLibraryService(db, media, directory),
              ),
            ],
            child: directorTestApp(
              Builder(
                builder: (context) => TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => AssetPreviewDialog(
                      asset: asset,
                      work: localWorkRef('preview'),
                      clipboard: clipboard,
                      onAddFrameToChat: (caption, image) async {
                        await WidgetsBinding.instance.endOfFrame;
                        if (reject) {
                          throw StateError('Source node is unavailable');
                        }
                        attached = (caption, image);
                      },
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        debugPrint('Preview harness mounted');
        await tester.pumpAndSettle();
        for (var opening = 0; opening < 2; opening++) {
          debugPrint('Opening preview $opening');
          await tester.tap(find.text('open'));
          await _waitFor(
            tester,
            () => find.byType(VideoPlayer).evaluate().isNotEmpty,
          );
          debugPrint('Preview $opening ready');
          expect(playback.player.value.size.width, info.width);
          expect(playback.player.value.size.height, info.height);
          expect(find.byType(VideoPlayer), findsOneWidget);
          expect(find.byType(Texture), findsOneWidget);
          expect(playback.player.value.isPlaying, false);
          expect(find.text('Delete'), findsNothing);
          expect(find.text('Export'), findsNothing);
          if (opening == 0) {
            final owner = playback.active.value!;
            // Keep the playback queue on the real event loop. Expire only the
            // first snapshot timer before the native reply can be dispatched.
            final firstCapture = runZoned(
              () => playback.captureFrame(owner),
              zoneSpecification: ZoneSpecification(
                createTimer: (self, parent, zone, duration, callback) {
                  final timer = parent.createTimer(zone, duration, callback);
                  if (duration == const Duration(seconds: 5)) {
                    zone.scheduleMicrotask(() {
                      if (timer.isActive) {
                        timer.cancel();
                        callback();
                      }
                    });
                  }
                  return timer;
                },
              ),
            );
            await expectLater(firstCapture, throwsA(isA<TimeoutException>()));
            final retry = await playback.captureFrame(owner);
            try {
              expect(retry.image.width, info.width);
              expect(retry.image.height, info.height);
            } finally {
              retry.image.dispose();
            }
          }
          await tester.tap(find.byTooltip('Play'));
          debugPrint('Preview $opening playing');
          await _waitFor(
            tester,
            () => playback.player.value.position.inMilliseconds >= 250,
          );
          await tester.tap(find.text('Copy current frame'));
          await _waitFor(
            tester,
            () => clipboard.items.length == opening * 2 + 1,
          );
          expect(playback.player.value.isPlaying, isTrue);
          final first = await _clipboardImage(clipboard.items.last);
          expect((first.width, first.height), (info.width, info.height));
          expect(
            first.getPixel(40, 40).b,
            greaterThan(200),
            reason:
                'Expected a blue frame, got ${first.getPixel(40, 40)} '
                'at ${playback.player.value.position}',
          );
          expect(first.getPixel(40, 40).r, lessThan(30));
          await tester.tap(find.byTooltip('Pause'));
          debugPrint('Preview $opening paused');
          await tester.pumpAndSettle();
          expect(playback.player.value.isPlaying, false);
          final slider = tester.widget<Slider>(find.byType(Slider));
          slider.onChanged!(1000);
          await _waitFor(
            tester,
            () => playback.player.value.position.inMilliseconds >= 900,
          );
          await tester.tap(find.text('Copy current frame'));
          await _waitFor(
            tester,
            () => clipboard.items.length == opening * 2 + 2,
          );
          expect(playback.player.value.isPlaying, isFalse);
          final afterSeek = await _clipboardImage(clipboard.items.last);
          expect(
            (afterSeek.width, afterSeek.height),
            (info.width, info.height),
          );
          expect(
            afterSeek.getPixel(40, 40).r,
            greaterThan(200),
            reason: 'Expected a red frame, got ${afterSeek.getPixel(40, 40)}',
          );
          expect(afterSeek.getPixel(40, 40).b, lessThan(30));
          if (opening == 0) {
            await tester.tap(find.byTooltip('Close'));
          } else {
            final player = playback.player;
            final position = player.value.position;
            await tester.tap(find.text('Add to chat'));
            await _waitFor(
              tester,
              () => find
                  .text("Couldn't add the video frame to chat")
                  .evaluate()
                  .isNotEmpty,
            );
            expect(find.byType(MediaPreviewDialog), findsOneWidget);
            expect(playback.player, same(player));
            expect(player.value.position, position);
            expect(attached, isNull);

            reject = false;
            await tester.tap(find.text('Add to chat'));
            await _waitFor(tester, () => attached != null);
            final (caption, image) = attached!;
            expect(image.name, endsWith('.png'));
            final decoded = img.decodePng(await image.readAsBytes())!;
            expect((decoded.width, decoded.height), (info.width, info.height));
            expect(decoded.getPixel(40, 40).r, greaterThan(200));
            expect(decoded.getPixel(40, 40).b, lessThan(30));
            final metadata = RegExp(
              r'^00:(\d\d)\.(\d{3}) · Approx\. frame (\d+)$',
            ).firstMatch(caption);
            expect(metadata, isNotNull, reason: caption);
            final milliseconds =
                int.parse(metadata![1]!) * 1000 + int.parse(metadata[2]!);
            expect(milliseconds, closeTo(1000, 100));
            expect(int.parse(metadata[3]!), closeTo(31, 3));
            expect(clipboard.items, hasLength(4));
          }
          debugPrint('Preview $opening closed');
          await tester.pumpAndSettle();
          expect(find.byType(MediaPreviewDialog), findsNothing);
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await playback.dispose();
        await db.close();
        await directory.delete(recursive: true);
      }
    },
    semanticsEnabled: false,
    timeout: const Timeout(Duration(seconds: 60)),
  );
}

class _Clipboard implements clip.ClipboardWriter {
  final items = <clip.DataWriterItem>[];

  @override
  Future<void> write(Iterable<clip.DataWriterItem> items) async {
    this.items.addAll(items);
  }
}

Future<img.Image> _clipboardImage(clip.DataWriterItem item) async {
  final data = await item.data.single;
  final representation =
      data.representations.single as raw.DataRepresentationSimple;
  expect(representation.format, clip.Formats.png.providerFormat);
  return img.decodePng(representation.data as Uint8List)!;
}

Future<void> _waitFor(WidgetTester tester, bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition() && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(
    condition(),
    true,
    reason: 'Native playback did not reach expected state',
  );
  await tester.pump();
}
