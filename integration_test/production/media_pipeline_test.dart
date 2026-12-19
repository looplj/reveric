// 职责: 在桌面宿主验证实际探测、H.264/AAC 编码、取消和播放器同进程共存。
// 关联文件:
//   lib/shared/services/production/media_service.dart
//   lib/shared/services/production/playback_service.dart
//   lib/shared/services/production/runtime.dart
//   test/fixtures/video_media.dart
//   lib/shared/services/ai/media/video.dart

import 'package:reveric/shared/models/asset_purpose.dart';
import 'package:drift/native.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fvp/src/lib.dart' show Libmdk;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/services/ai/files/session_files.dart';
import 'package:reveric/shared/services/ai/media/video.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/production/playback_service.dart';
import '../../test/fixtures/video_media.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'packaged software encoder and one player coexist with probe cancellation and failure',
    (tester) async {
      final playback = PlaybackService();
      final media = MediaService(FfmpegRunner());
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.runAsync(() async {
        final directory = await Directory.systemTemp.createTemp(
          'reveric_media_pipeline_',
        );
        EncodedMedia? encoded;
        final previousFfmpegEnv = Platform.isWindows
            ? Platform.environment.entries
                  .where((entry) => entry.key.toUpperCase() == 'FFMPEG')
                  .firstOrNull
                  ?.value
            : null;
        try {
          if (Platform.isWindows) {
            // 指向当前可执行文件，验证 MDK 不会被外部 FFMPEG 环境变量劫持。
            _setWindowsEnv('FFMPEG', Platform.resolvedExecutable);
          }
          for (var i = 0; i < 24; i++) {
            await File(
              '${directory.path}/frame-${i.toString().padLeft(3, '0')}.png',
            ).writeAsBytes(base64Decode(videoReferencePngBase64));
          }
          final audio = '${directory.path}/tone.wav';
          final initialFfmpeg = Platform.isWindows
              ? _windowsModule('ffmpeg.dll')
              : nullptr;
          final runner = FfmpegRunner();
          final version = await runner.execute(
            ['-version'],
            probe: false,
            cancellation: MediaCancellation(),
          );
          expect(version, contains('8.1.2'));
          debugPrint('Native FFmpeg version: ${version.split("\n").first}');
          final configuration = await runner.execute(
            ['-buildconf'],
            probe: false,
            cancellation: MediaCancellation(),
          );
          expect(configuration, contains('--enable-libx264'));
          expect(configuration, contains('--enable-gpl'));
          debugPrint('Native FFmpeg configuration: $configuration');
          final capabilities = await runner.execute(
            ['-hide_banner', '-encoders'],
            probe: false,
            cancellation: MediaCancellation(),
          );
          expect(capabilities, contains('libx264'));
          expect(capabilities, contains('aac'));
          await runner.execute(
            [
              '-y',
              '-f',
              'lavfi',
              '-i',
              'sine=frequency=440:duration=1',
              '-c:a',
              'pcm_s16le',
              audio,
            ],
            probe: false,
            cancellation: MediaCancellation(),
          );
          expect((await media.probe(audio)).hasAudio, true);
          final rawProbe = await runner.execute(
            ['-show_format', '-show_streams', '-of', 'json', audio],
            probe: true,
            cancellation: MediaCancellation(),
          );
          expect((jsonDecode(rawProbe) as Map)['streams'], isNotEmpty);
          encoded = await media
              .encodeVideo(
                inputPath: '${directory.path}/frame-%03d.png',
                audioPath: audio,
                imageSequence: true,
                width: 64,
                height: 96,
                fps: 24,
                duration: const Duration(seconds: 1),
              )
              .result;
          expect(encoded.info.videoCodec, 'h264');
          expect(encoded.info.audioCodec, 'aac');
          expect(encoded.info.pixelFormat, 'yuv420p');
          expect(encoded.info.duration.inMilliseconds, closeTo(1000, 100));
          expect(encoded.info.frameRate, 24);
          final files = SessionFiles(
            root: directory.path,
            novelId: 'native-media',
          );
          for (final action in ['visualize', 'watch']) {
            final result = await readVideoInterval(
              runner,
              files,
              'check',
              encoded.file,
              action,
              {'start_ms': 0, 'end_ms': 500},
              MediaCancellation(),
            );
            expect(
              result['cells'],
              action == 'watch' ? hasLength(12) : isNotEmpty,
            );
            expect(result['content'], contains(containsPair('type', 'image')));
            if (action == 'visualize') {
              expect(result['scanned_frames'], 4);
            }
          }
          final db = AppDatabase.forTest(NativeDatabase.memory());
          try {
            final library = MediaLibraryService(
              db,
              media,
              Directory('${directory.path}/library'),
            );
            for (final input in [
              File('${directory.path}/frame-000.png'),
              File(audio),
              encoded.file,
            ]) {
              final name = input == encoded.file
                  ? '输出.mp4'
                  : input.uri.pathSegments.last;
              final asset = await library.importFile(
                input,
                name: name,
                novelId: 'native-media',
                purpose: AssetPurpose.production_upload,
                cancellation: MediaCancellation(),
              );
              expect(
                await File(library.resolve(asset)).readAsBytes(),
                await input.readAsBytes(),
              );
              expect(
                asset.type,
                input == encoded.file
                    ? 'video'
                    : name.endsWith('.png')
                    ? 'image'
                    : 'audio',
              );
              final export =
                  '${directory.path}/export-${asset.id}.${name.split('.').last}';
              await library.exportFile(asset, export);
              expect(
                await File(export).readAsBytes(),
                await input.readAsBytes(),
              );
              if (asset.type != 'image') {
                expect(asset.durationMs, greaterThan(0));
              }
            }
            expect(await db.assetDao.watchAssets().first, hasLength(3));
          } finally {
            await db.close();
          }
          for (var i = 0; i < 2; i++) {
            await playback.open(
              owner: 'video',
              path: encoded.file.path,
              play: true,
            );
            _expectSharedFfmpeg(initialFfmpeg);
            final info = await media.probe(encoded.file.path);
            expect(info.width, 64);
            expect(info.height, 96);
            await playback.release('video');
            await playback.open(owner: 'audio', path: audio, play: true);
            await playback.release('audio');
            final second = await media
                .encodeVideo(
                  inputPath: encoded.file.path,
                  width: 64,
                  height: 96,
                )
                .result;
            expect(second.info.videoCodec, 'h264');
            await second.dispose();
          }
          final cancel = MediaCancellation();
          final running = runner.execute(
            [
              '-y',
              '-re',
              '-f',
              'lavfi',
              '-i',
              'testsrc=size=64x96:rate=24',
              '-t',
              '60',
              '-pix_fmt',
              'yuv420p',
              '-c:v',
              'libx264',
              '${directory.path}/cancel.mp4',
            ],
            probe: false,
            cancellation: cancel,
          );
          final cancelled = expectLater(
            running,
            throwsA(
              isA<MediaException>().having(
                (e) => e.reason,
                'reason',
                MediaFailure.cancelled,
              ),
            ),
          );
          await Future<void>.delayed(const Duration(milliseconds: 200));
          await cancel.cancel();
          await cancelled;
          final corrupt = await File(
            '${directory.path}/corrupt.mp4',
          ).writeAsString('not media');
          await expectLater(
            media.probe(corrupt.path),
            throwsA(isA<MediaException>()),
          );
        } finally {
          if (Platform.isWindows) {
            _setWindowsEnv('FFMPEG', previousFfmpegEnv);
          }
          await playback.dispose();
          await encoded?.dispose();
          await directory.delete(recursive: true);
        }
      });
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}

final _getModuleHandle = DynamicLibrary.open('kernel32.dll')
    .lookupFunction<
      Pointer<Void> Function(Pointer<Utf16>),
      Pointer<Void> Function(Pointer<Utf16>)
    >('GetModuleHandleW');

final _setEnvironmentVariable = DynamicLibrary.open('kernel32.dll')
    .lookupFunction<
      Int32 Function(Pointer<Utf16>, Pointer<Utf16>),
      int Function(Pointer<Utf16>, Pointer<Utf16>)
    >('SetEnvironmentVariableW');

final _wputenvS = DynamicLibrary.open('ucrtbase.dll')
    .lookupFunction<
      Int32 Function(Pointer<Utf16>, Pointer<Utf16>),
      int Function(Pointer<Utf16>, Pointer<Utf16>)
    >('_wputenv_s');

Pointer<Void> _windowsModule(String path) =>
    using((arena) => _getModuleHandle(path.toNativeUtf16(allocator: arena)));

void _setWindowsEnv(String name, String? value) {
  using((arena) {
    final key = name.toNativeUtf16(allocator: arena);
    if (value == null) {
      _wputenvS(key, ''.toNativeUtf16(allocator: arena));
      _setEnvironmentVariable(key, nullptr);
    } else {
      final native = value.toNativeUtf16(allocator: arena);
      _wputenvS(key, native);
      _setEnvironmentVariable(key, native);
    }
  });
}

void _expectSharedFfmpeg(Pointer<Void> initialFfmpeg) {
  if (Platform.isMacOS) {
    final process = DynamicLibrary.process();
    final count = process.lookupFunction<Uint32 Function(), int Function()>(
      '_dyld_image_count',
    );
    final name = process
        .lookupFunction<
          Pointer<Utf8> Function(Uint32),
          Pointer<Utf8> Function(int)
        >('_dyld_get_image_name');
    final paths = List.generate(count(), (i) => name(i).toDartString());
    final codecs = paths
        .where((p) => p.contains('avcodec') || p.contains('Avcodec'))
        .toList();
    expect(codecs, hasLength(1));
    expect(codecs.single, contains('libavcodec.framework'));
    expect(paths.any((p) => RegExp(r'libffmpeg\.\d').hasMatch(p)), false);
    expect(paths.any((p) => p.contains('mdk.framework')), true);
    debugPrint('Shared playback/encoding codec: ${codecs.single}');
  } else if (Platform.isWindows) {
    expect(_windowsModule('ffmpeg.dll'), initialFfmpeg);
    expect(_windowsModule('mdk.dll'), isNot(nullptr));
    expect(_windowsModule('ffmpeg-9.dll'), nullptr);
    expect(_windowsModule('libmpv-2.dll'), nullptr);
    using((arena) {
      // FFmpegKit 也会加载这些 DLL，单凭进程模块列表无法证明 MDK 使用了它们。
      final directory = p.dirname(Platform.resolvedExecutable);
      for (final file in [
        'avutil-60.dll',
        'swresample-6.dll',
        'swscale-9.dll',
        'avcodec-62.dll',
        'avformat-62.dll',
        'avfilter-11.dll',
        'avdevice-62.dll',
      ]) {
        final expected = _windowsModule(p.join(directory, file));
        expect(expected, isNot(nullptr), reason: file);
        final key = file.split('-').first.toNativeUtf8(allocator: arena);
        final bound = arena<Pointer<Void>>();
        expect(
          Libmdk.instance.MDK_getGlobalOptionPtr(key.cast(), bound),
          isTrue,
          reason: file,
        );
        expect(bound.value, expected, reason: file);
      }
      final avutilConfig =
          DynamicLibrary.open(p.join(directory, 'avutil-60.dll'))
              .lookupFunction<
                Pointer<Utf8> Function(),
                Pointer<Utf8> Function()
              >('avutil_configuration')()
              .toDartString();
      final mdkConfigKey = 'ffmpeg.configuration'.toNativeUtf8(
        allocator: arena,
      );
      final mdkConfig = arena<Pointer<Char>>();
      expect(
        Libmdk.instance.MDK_getGlobalOptionString(
          mdkConfigKey.cast(),
          mdkConfig,
        ),
        isTrue,
      );
      expect(mdkConfig.value, isNot(nullptr));
      expect(mdkConfig.value.cast<Utf8>().toDartString(), avutilConfig);
      final mdkVersionKey = 'ffmpeg.version'.toNativeUtf8(allocator: arena);
      final mdkVersion = arena<Int>();
      expect(
        Libmdk.instance.MDK_getGlobalOptionInt32(
          mdkVersionKey.cast(),
          mdkVersion,
        ),
        isTrue,
      );
      expect(mdkVersion.value, 8);
    });
  }
}
