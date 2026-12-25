// 职责: 编排代码合成脚本的校验、单帧/拼图检查与分块流式 GPU 渲染、音频混音及 MP4 封装校验。
// 关联文件:
//   lib/shared/services/compose/js_runtime.dart
//   lib/shared/services/compose/frame_decoder.dart
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/compose/audio_mixer.dart
//   lib/shared/services/production/ffmpeg_runner.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/file-access.md

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../logger/app_logger.dart';
import '../../models/production/media.dart';
import '../production/contact_sheet.dart';
import '../production/ffmpeg_runner.dart';
import 'audio_mixer.dart';
import 'canvas_renderer.dart';
import 'draw_list.dart';
import 'frame_decoder.dart';
import 'js_runtime.dart';

final _log = AppLogger.forModule('ComposeRender');

typedef ComposeSourceResolver =
    Future<Map<String, File>> Function(Map<String, ComposeSourceSpec> sources);

typedef ComposeProgressCallback =
    void Function(String stage, double progress, int renderedFrames, int totalFrames);

class ComposeValidationResult {
  const ComposeValidationResult({
    required this.config,
    required this.diagnostics,
  });

  final ComposeConfig config;
  final Map<String, dynamic> diagnostics;
}

class ComposeVideoResult {
  const ComposeVideoResult({
    required this.file,
    required this.width,
    required this.height,
    required this.fps,
    required this.frameCount,
    required this.durationSec,
    required this.hasAudio,
    required this.bytes,
  });

  final File file;
  final int width;
  final int height;
  final int fps;
  final int frameCount;
  final double durationSec;
  final bool hasAudio;
  final int bytes;
}

/// 短生命周期合成编排器，每次操作新建实例，用完即清理临时目录。
class ComposeRenderOrchestrator {
  ComposeRenderOrchestrator({
    FfmpegRunner? runner,
    ComposeCanvasRenderer? renderer,
  }) : _runner = runner ?? FfmpegRunner(),
       _renderer = renderer ?? ComposeCanvasRenderer();

  final FfmpegRunner _runner;
  final ComposeCanvasRenderer _renderer;

  /// 快速校验脚本配置、首尾帧 DrawList 和音频计划，不触发解码与渲染。
  Future<ComposeValidationResult> validate(String source) async {
    final session = await ComposeJsSession.open(source);
    try {
      final config = session.config;
      final sampleIndices = config.durationFrames == 1
          ? <int>[0]
          : <int>[0, config.durationFrames - 1];
      final sampleFrames = await session.evaluateFrames(sampleIndices);
      final audio = await session.evaluateAudio();
      return ComposeValidationResult(
        config: config,
        diagnostics: {
          'width': config.width,
          'height': config.height,
          'fps': config.fps,
          'duration_frames': config.durationFrames,
          'duration_seconds': config.durationSeconds,
          'source_keys': config.sources.keys.toList(growable: false),
          'first_frame_ops': sampleFrames.first.ops.length,
          'last_frame_ops': sampleFrames.last.ops.length,
          'audio_event_count': audio.events.length,
        },
      );
    } finally {
      await session.close();
    }
  }

  /// 秒级渲染指定帧号（1–16 帧）并拼成带帧号/时间标签的 JPEG 检查图。
  Future<ContactSheet> renderFrames({
    required String source,
    required List<int> frameNumbers,
    required ComposeSourceResolver resolveSources,
    MediaCancellation? cancellation,
    double scale = 1.0,
  }) async {
    final token = cancellation ?? MediaCancellation();
    final session = await ComposeJsSession.open(source);
    final tempDir = await Directory.systemTemp.createTemp('reveric_compose_frames_');
    ComposeFrameDecoder? decoder;
    try {
      final config = session.config;
      final validated = contactSheetPositions(
        frameNumbers,
        'frames',
        end: config.durationFrames,
      );
      final resolvedSources = await resolveSources(config.sources);
      final plans = await session.evaluateFrames(validated);
      decoder = ComposeFrameDecoder(
        runner: _runner,
        sources: resolvedSources,
        tempDir: tempDir,
      );
      await decoder.preload(collectFrameMediaRequests(plans), token);

      final captures = <Uint8List>[];
      final cells = <Map<String, dynamic>>[];
      for (final plan in plans) {
        if (token.cancelled) {
          throw const MediaException(MediaFailure.cancelled);
        }
        final png = await _renderer.renderFrame(
          plan,
          width: config.width,
          height: config.height,
          decoder: decoder,
          scale: scale,
          asPng: true,
        );
        captures.add(png);
        final timeMs = (plan.frame * 1000 / config.fps).round();
        cells.add({
          'frame': plan.frame,
          'timestamp_ms': timeMs,
          'label': '#${plan.frame} (${(timeMs / 1000).toStringAsFixed(2)}s)',
        });
        await Future<void>.delayed(Duration.zero);
      }

      final outW = math.max(2, ((config.width * scale) / 2).round() * 2);
      final outH = math.max(2, ((config.height * scale) / 2).round() * 2);
      return await composeContactSheet(captures, cells, outW, outH);
    } finally {
      decoder?.dispose();
      await session.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  }

  /// 分块 GPU 合成 + 流式 rawRgba 编码（每块编完立刻删 rawRgba）+ 混音 + `-xerror` 全片校验。
  Future<ComposeVideoResult> renderVideo({
    required String source,
    required ComposeSourceResolver resolveSources,
    required File outputFile,
    MediaCancellation? cancellation,
    ComposeProgressCallback? onProgress,
    double scale = 1.0,
    int? chunkSize,
    int crf = 16,
  }) async {
    final token = cancellation ?? MediaCancellation();
    final session = await ComposeJsSession.open(source);
    final tempDir = await Directory.systemTemp.createTemp('reveric_compose_render_');
    ComposeFrameDecoder? decoder;
    try {
      final config = session.config;
      final totalFrames = config.durationFrames;
      final outW = math.max(2, ((config.width * scale) / 2).round() * 2);
      final outH = math.max(2, ((config.height * scale) / 2).round() * 2);
      final framesPerChunk = chunkSize ??
          ((Platform.isAndroid || Platform.isIOS) ? 16 : 48);

      onProgress?.call('prepare', 0.0, 0, totalFrames);
      final resolvedSources = await resolveSources(config.sources);
      final audioPlan = await session.evaluateAudio();
      decoder = ComposeFrameDecoder(
        runner: _runner,
        sources: resolvedSources,
        tempDir: tempDir,
        enableIntraProxy: true,
      );

      final partFiles = <File>[];
      var rendered = 0;
      // 在 Apple 平台上优先尝试 h264_videotoolbox 硬件编码；若首块失败则整片统一回退到 libx264，
      // 确保所有分块 SPS/PPS 一致以支持无损 concat copy。
      var useVideoToolbox = Platform.isMacOS || Platform.isIOS;
      for (var start = 0; start < totalFrames; start += framesPerChunk) {
        if (token.cancelled) {
          throw const MediaException(MediaFailure.cancelled);
        }
        final end = math.min(totalFrames, start + framesPerChunk);
        final chunkIndices = [for (var f = start; f < end; f++) f];
        final plans = await session.evaluateFrames(chunkIndices);
        await decoder.preload(collectFrameMediaRequests(plans), token);

        final rawChunk = File(p.join(tempDir.path, 'chunk_${partFiles.length}.rgba'));
        final partMp4 = File(p.join(tempDir.path, 'part_${partFiles.length}.mp4'));
        try {
          final sink = rawChunk.openWrite();
          try {
            for (final plan in plans) {
              if (token.cancelled) {
                throw const MediaException(MediaFailure.cancelled);
              }
              final rgba = await _renderer.renderFrame(
                plan,
                width: config.width,
                height: config.height,
                decoder: decoder,
                scale: scale,
                asPng: false,
              );
              sink.add(rgba);
              rendered++;
              onProgress?.call(
                'render',
                0.85 * (rendered / totalFrames),
                rendered,
                totalFrames,
              );
              // 协作让出主事件循环，避免离屏渲染冻结 UI 与取消操作。
              await Future<void>.delayed(Duration.zero);
            }
          } finally {
            await sink.close();
          }

          useVideoToolbox = await _encodeChunk(
            rawChunk: rawChunk,
            partMp4: partMp4,
            outW: outW,
            outH: outH,
            fps: config.fps,
            crf: crf,
            allowVideoToolbox: useVideoToolbox && partFiles.isEmpty,
            forceVideoToolbox: useVideoToolbox && partFiles.isNotEmpty,
            cancellation: token,
          );
          partFiles.add(partMp4);
        } finally {
          if (await rawChunk.exists()) {
            await rawChunk.delete();
          }
        }
      }

      // 释放所有视频帧纹理后再混音封装，降低内存峰值。
      decoder.dispose();
      decoder = null;

      onProgress?.call('audio', 0.88, totalFrames, totalFrames);
      File? audioFile;
      if (!audioPlan.isEmpty) {
        final mixer = ComposeAudioMixer(
          runner: _runner,
          sources: resolvedSources,
          tempDir: tempDir,
        );
        audioFile = await mixer.render(
          audioPlan,
          durationSec: config.durationSeconds,
          cancellation: token,
        );
      }

      onProgress?.call('mux', 0.93, totalFrames, totalFrames);
      final concatFile = File(p.join(tempDir.path, 'concat.txt'));
      final concatLines = [
        for (final part in partFiles)
          "file '${part.path.replaceAll("'", "'\\''")}'",
      ];
      await concatFile.writeAsString('${concatLines.join('\n')}\n', flush: true);

      await outputFile.parent.create(recursive: true);
      final stagedOut = File('${outputFile.path}.part.mp4');
      try {
        await _runner.execute(
          [
            '-y',
            '-f',
            'concat',
            '-safe',
            '0',
            '-i',
            concatFile.path,
            if (audioFile != null) ...[
              '-f',
              'f32le',
              '-ar',
              '$composeAudioSampleRate',
              '-ac',
              '2',
              '-i',
              audioFile.path,
            ],
            '-map',
            '0:v:0',
            if (audioFile != null) ...[
              '-map',
              '1:a:0',
              '-c:a',
              'aac',
              '-b:a',
              '192k',
              '-shortest',
            ] else ...[
              '-an',
            ],
            '-c:v',
            'copy',
            '-movflags',
            '+faststart',
            stagedOut.path,
          ],
          probe: false,
          cancellation: token,
        );

        onProgress?.call('verify', 0.97, totalFrames, totalFrames);
        // 全片解码校验，确保无损坏帧或容器错误。
        await _runner.execute(
          ['-v', 'error', '-xerror', '-i', stagedOut.path, '-f', 'null', '-'],
          probe: false,
          cancellation: token,
        );
        final probeJson = await _runner.execute(
          ['-v', 'error', '-of', 'json', '-show_format', '-show_streams', stagedOut.path],
          probe: true,
          cancellation: token,
        );
        final info = MediaInfo.fromProbe(
          jsonDecode(probeJson) as Map<String, dynamic>,
        );
        if (!info.hasVideo || info.width != outW || info.height != outH) {
          throw const MediaException(MediaFailure.encoding_failed);
        }
        if (await outputFile.exists()) {
          await outputFile.delete();
        }
        await stagedOut.rename(outputFile.path);
        final bytes = await outputFile.length();
        onProgress?.call('done', 1.0, totalFrames, totalFrames);
        return ComposeVideoResult(
          file: outputFile,
          width: outW,
          height: outH,
          fps: config.fps,
          frameCount: totalFrames,
          durationSec: info.duration.inMicroseconds / 1000000.0,
          hasAudio: info.hasAudio,
          bytes: bytes,
        );
      } catch (error, stack) {
        if (await stagedOut.exists()) {
          await stagedOut.delete();
        }
        _log.error(
          'compose render failed output=${p.basename(outputFile.path)}',
          error: error,
          stackTrace: stack,
        );
        rethrow;
      }
    } finally {
      decoder?.dispose();
      await session.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  }

  /// 编码单个 rawRgba 分块为 MP4；返回后续分块是否继续使用 VideoToolbox 硬件编码。
  Future<bool> _encodeChunk({
    required File rawChunk,
    required File partMp4,
    required int outW,
    required int outH,
    required int fps,
    required int crf,
    required bool allowVideoToolbox,
    required bool forceVideoToolbox,
    required MediaCancellation cancellation,
  }) async {
    final commonInput = [
      '-y',
      '-f',
      'rawvideo',
      '-pixel_format',
      'rgba',
      '-video_size',
      '${outW}x$outH',
      '-framerate',
      '$fps',
      '-i',
      rawChunk.path,
      '-vf',
      'scale=out_color_matrix=bt709:out_range=tv,format=yuv420p',
    ];
    final commonColor = [
      '-colorspace',
      'bt709',
      '-color_primaries',
      'bt709',
      '-color_trc',
      'bt709',
      '-video_track_timescale',
      '${fps * 1000}',
      partMp4.path,
    ];

    if (allowVideoToolbox || forceVideoToolbox) {
      final vtQuality = (108 - crf * 2.1).round().clamp(45, 88);
      try {
        await _runner.execute(
          [
            ...commonInput,
            '-c:v',
            'h264_videotoolbox',
            '-q:v',
            '$vtQuality',
            '-allow_sw',
            '1',
            '-realtime',
            '0',
            ...commonColor,
          ],
          probe: false,
          cancellation: cancellation,
        );
        return true;
      } on MediaException catch (error) {
        if (error.reason == MediaFailure.cancelled || forceVideoToolbox) {
          rethrow;
        }
        // 首块硬件编码失败时回退到 libx264，后续所有分块保持统一编码器。
      }
    }

    await _runner.execute(
      [
        ...commonInput,
        '-c:v',
        'libx264',
        '-preset',
        'veryfast',
        '-crf',
        '$crf',
        '-threads',
        '0',
        ...commonColor,
      ],
      probe: false,
      cancellation: cancellation,
    );
    return false;
  }
}
