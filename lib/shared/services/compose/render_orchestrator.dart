// 职责: 编排合成脚本校验、单帧与拼图检查、分批 GPU 渲染、连续编码、混音和 MP4 封装校验。
// 关联文件:
//   lib/shared/services/compose/js_runtime.dart
//   lib/shared/services/compose/frame_decoder.dart
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/compose/audio_mixer.dart
//   lib/shared/services/compose/video_encoder.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/file-access.md

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:path/path.dart' as p;

import '../../logger/app_logger.dart';
import '../../models/production/media.dart';
import '../production/contact_sheet.dart';
import '../production/ffmpeg_runner.dart';
import '../production/runtime.dart';
import 'audio_mixer.dart';
import 'beat.dart';
import 'canvas_renderer.dart';
import 'draw_list.dart';
import 'frame_decoder.dart';
import 'inspection.dart';
import 'js_runtime.dart';
import 'video_encoder.dart';

final _log = AppLogger.forModule('ComposeRender');

typedef ComposeSourceResolver =
    Future<Map<String, File>> Function(Map<String, ComposeSourceSpec> sources);

typedef ComposeProgressCallback =
    void Function(
      String stage,
      double progress,
      int renderedFrames,
      int totalFrames,
    );

/// 在原时间线上选取与 `[startSec, endSec)` 相交的完整帧。
({int start, int end}) composeFrameRange({
  required int fps,
  required int durationFrames,
  double? startSec,
  double? endSec,
}) {
  final start = startSec ?? 0;
  final end = endSec ?? durationFrames / fps;
  if (!start.isFinite ||
      !end.isFinite ||
      start < 0 ||
      start >= end ||
      end > durationFrames / fps) {
    throw ComposeException(
      'invalid_argument',
      'Expected 0 <= start_sec < end_sec <= ${durationFrames / fps}.',
    );
  }
  // 消除例如 0.58 * 50 在边界上的浮点舍入误差。
  final first = math.min(durationFrames - 1, (start * fps + 1e-9).floor());
  return (start: first, end: math.max(first + 1, (end * fps - 1e-9).ceil()));
}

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

  /// 默认检查首尾帧，支持指定帧和分块全片检查。仅脚本访问素材元数据时才探测。
  Future<ComposeValidationResult> validate(
    String source, {
    List<int>? frames,
    bool allFrames = false,
    ComposeSourceResolver? resolveSources,
  }) async {
    final session = await ComposeJsSession.open(source);
    final files = <String, File>{};
    final decoder = ComposeFrameDecoder(
      runner: _runner,
      sources: files,
      tempDir: Directory.systemTemp,
    );
    try {
      final config = session.config;
      if (frames != null &&
          (allFrames ||
              frames.isEmpty ||
              frames.length > config.durationFrames ||
              frames.any((f) => f < 0 || f >= config.durationFrames))) {
        throw const ComposeException(
          'invalid_argument',
          'Use either all_frames or a non-empty list of frames in range.',
        );
      }
      if (resolveSources != null) {
        final token = MediaCancellation();
        Future<File> resolve(String key) async {
          final spec = config.sources[key];
          if (spec == null) {
            throw ComposeException('source_missing', 'Unknown source "$key".');
          }
          if (!files.containsKey(key)) {
            files.addAll(await resolveSources({key: spec}));
          }
          return files[key]!;
        }

        session.sourceMetadataLoader = (key) async {
          await resolve(key);
          return decoder.sourceMetadata(key, token);
        };
        session.beatLoader = (key) async => loadComposeBeat(
          await resolve(key),
          _runner,
          token,
          config.durationSeconds,
        );
      }
      final indices = allFrames
          ? List.generate(config.durationFrames, (i) => i)
          : frames ??
                [0, if (config.durationFrames > 1) config.durationFrames - 1];
      int? firstOps, lastOps;
      var peak = 0;
      await for (final plans in session.frameBatches(indices, maxFrames: 16)) {
        for (final plan in plans) {
          if (plan.frame == 0) {
            firstOps = plan.ops.length;
          }
          if (plan.frame == config.durationFrames - 1) {
            lastOps = plan.ops.length;
          }
          peak = math.max(peak, plan.ops.length);
          for (final (opIndex, op) in plan.ops.indexed) {
            final key = op['source'];
            if (const {
                  'drawVideo',
                  'drawImage',
                  'drawAtlas',
                }.contains(op['op']) &&
                !config.sources.containsKey(key)) {
              throw ComposeException(
                'invalid_script',
                'Frame ${plan.frame} ${op['op']} references unknown source "$key".',
                details: {
                  'frame': plan.frame,
                  'op': op['op'],
                  'op_index': opIndex,
                  'field': 'source',
                },
              );
            }
          }
        }
      }
      final audio = await session.evaluateAudio();
      for (var i = 0; i < audio.events.length; i++) {
        final event = audio.events[i];
        if (event['kind'] == 'clip' &&
            !config.sources.containsKey(event['source'])) {
          throw ComposeException(
            'invalid_script',
            'audio.events[$i] references unknown source "${event['source']}".',
            details: {'field': 'audio.events[$i].source'},
          );
        }
      }
      return ComposeValidationResult(
        config: config,
        diagnostics: {
          'width': config.width,
          'height': config.height,
          'fps': config.fps,
          'duration_frames': config.durationFrames,
          'duration_seconds': config.durationSeconds,
          'source_keys': config.sources.keys.toList(growable: false),
          'first_frame_ops': ?firstOps,
          'last_frame_ops': ?lastOps,
          'validated_frame_count': indices.length,
          if (!allFrames) 'validated_frames': indices,
          'max_frame_ops': peak,
          'audio_event_count': audio.events.length,
        },
      );
    } finally {
      await Future.wait([decoder.dispose(), session.close()]);
    }
  }

  /// 默认均匀检查最多 16 帧，显式全片检查逐帧统计，始终只保留上一张缩略图。
  Future<Map<String, dynamic>> inspect(
    String source, {
    required ComposeSourceResolver resolveSources,
    List<int>? frames,
    bool allFrames = false,
    MediaCancellation? cancellation,
  }) async {
    final token = cancellation ?? MediaCancellation();
    final session = await ComposeJsSession.open(source);
    final dir = await Directory.systemTemp.createTemp('reveric_inspect_');
    ComposeFrameDecoder? decoder;
    try {
      final config = session.config;
      final n = config.durationFrames;
      if (frames != null && allFrames) {
        throw const ComposeException(
          'invalid_argument',
          'Choose frames or all_frames.',
        );
      }
      final count = allFrames ? n : math.min(n, 16);
      final indices = frames == null
          ? List.generate(
              count,
              (i) => count == 1 ? 0 : (i * (n - 1) / (count - 1)).round(),
            )
          : (contactSheetPositions(frames, 'frames', end: n).toSet().toList()
              ..sort());
      final files = await resolveSources(config.sources);
      final active = ComposeFrameDecoder(
        runner: _runner,
        sources: files,
        tempDir: dir,
      );
      decoder = active;
      session.sourceMetadataLoader = (key) => active.sourceMetadata(key, token);
      session.beatLoader = (key) =>
          loadComposeBeat(files[key]!, _runner, token, config.durationSeconds);
      final check = ComposeInspection();
      final scale = math.min(1.0, 384 / math.max(config.width, config.height));
      await for (final plans in session.frameBatches(indices, maxFrames: 16)) {
        await for (final batch in active.preparedBatches(plans, token)) {
          for (final plan in batch) {
            if (token.cancelled) {
              throw const MediaException(MediaFailure.cancelled);
            }
            check.begin(plan);
            check.pixels(
              await _renderer.renderFrame(
                plan,
                width: config.width,
                height: config.height,
                decoder: active,
                scale: scale,
                inspection: check,
              ),
            );
          }
        }
      }
      _renderer.releaseTextures();
      await active.dispose();
      decoder = null;
      final audio = await session.evaluateAudio();
      if (!audio.isEmpty) {
        final mixer = ComposeAudioMixer(
          runner: _runner,
          sources: files,
          tempDir: dir,
        );
        await mixer.render(
          audio,
          durationSec: config.durationSeconds,
          cancellation: token,
          onSamples: check.audio,
        );
      }
      return check.result(indices, n);
    } finally {
      await _closeRender(decoder, session, dir);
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
    final tempDir = await Directory.systemTemp.createTemp(
      'reveric_compose_frames_',
    );
    ComposeFrameDecoder? decoder;
    try {
      final config = session.config;
      final validated = contactSheetPositions(
        frameNumbers,
        'frames',
        end: config.durationFrames,
      );
      final resolvedSources = await resolveSources(config.sources);
      decoder = ComposeFrameDecoder(
        runner: _runner,
        sources: resolvedSources,
        tempDir: tempDir,
      );
      session.beatLoader = (key) => loadComposeBeat(
        resolvedSources[key]!,
        _runner,
        token,
        config.durationSeconds,
      );
      final activeDecoder = decoder;
      session.sourceMetadataLoader = (key) =>
          activeDecoder.sourceMetadata(key, token);
      final batches = session
          .frameBatches(validated)
          .asyncExpand((plans) => activeDecoder.preparedBatches(plans, token));

      final captures = <Uint8List>[];
      final cells = <Map<String, dynamic>>[];
      await for (final batch in batches) {
        for (final plan in batch) {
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
      }

      final outW = math.max(2, ((config.width * scale) / 2).round() * 2);
      final outH = math.max(2, ((config.height * scale) / 2).round() * 2);
      return await composeContactSheet(captures, cells, outW, outH);
    } finally {
      await _closeRender(decoder, session, tempDir);
    }
  }

  /// 分批规划和渲染，使用单个 H.264 会话连续编码，混音后执行全片校验。
  Future<ComposeVideoResult> renderVideo({
    required String source,
    required ComposeSourceResolver resolveSources,
    required File outputFile,
    MediaCancellation? cancellation,
    ComposeProgressCallback? onProgress,
    double scale = 1.0,
    int? chunkSize,
    int crf = 16,
    double? startSec,
    double? endSec,
  }) async {
    final token = cancellation ?? MediaCancellation();
    final session = await ComposeJsSession.open(source);
    final tempDir = await Directory.systemTemp.createTemp(
      'reveric_compose_render_',
    );
    ComposeFrameDecoder? decoder;
    ComposeVideoEncoder? encoder;
    try {
      final config = session.config;
      final range = composeFrameRange(
        fps: config.fps,
        durationFrames: config.durationFrames,
        startSec: startSec,
        endSec: endSec,
      );
      final totalFrames = range.end - range.start;
      final outW = math.max(2, ((config.width * scale) / 2).round() * 2);
      final outH = math.max(2, ((config.height * scale) / 2).round() * 2);
      if (chunkSize != null && chunkSize <= 0) {
        throw const ComposeException(
          'invalid_argument',
          'chunkSize must be positive.',
        );
      }
      final mobile = Platform.isAndroid || Platform.isIOS;
      final framesPerChunk = math.min(chunkSize ?? (mobile ? 16 : 48), 48);

      onProgress?.call('prepare', 0.0, 0, totalFrames);
      final resolvedSources = await resolveSources(config.sources);
      decoder = ComposeFrameDecoder(
        runner: _runner,
        sources: resolvedSources,
        tempDir: tempDir,
        enableIntraProxy:
            totalFrames > framesPerChunk &&
            (totalFrames > framesPerChunk * 3 ||
                (startSec == null && endSec == null)),
      );
      session.beatLoader = (key) => loadComposeBeat(
        resolvedSources[key]!,
        _runner,
        token,
        config.durationSeconds,
      );
      final activeDecoder = decoder;
      session.sourceMetadataLoader = (key) =>
          activeDecoder.sourceMetadata(key, token);
      final audioPlan = await session.evaluateAudio();

      final video = File(p.join(tempDir.path, 'video.mp4'));
      await initializeMediaRuntime();
      encoder = await ComposeVideoEncoder.open(
        file: video,
        width: outW,
        height: outH,
        fps: config.fps,
        crf: crf,
        cancellation: token,
      );
      final frames = List.generate(totalFrames, (i) => range.start + i);
      await for (final plans in session.frameBatches(
        frames,
        maxFrames: framesPerChunk,
      )) {
        if (token.cancelled) {
          throw const MediaException(MediaFailure.cancelled);
        }
        final end = plans.last.frame + 1;
        // 仅比较相邻帧的整份指令，含采样时间、变换和特效参数。不要根据源帧号猜测。
        final distinct = <ComposeFramePlan>[
          for (var i = 0; i < plans.length; i++)
            if (i == 0 ||
                !const DeepCollectionEquality().equals(
                  plans[i - 1].ops,
                  plans[i].ops,
                ))
              plans[i],
        ];
        // 相同画面只传一次。用下一幅画面的绝对帧号或批次末尾计算持续帧数。
        var index = 0;
        await for (final batch in activeDecoder.preparedBatches(
          distinct,
          token,
        )) {
          for (final plan in batch) {
            if (token.cancelled) {
              throw const MediaException(MediaFailure.cancelled);
            }
            final rgba = await _renderer.renderFrame(
              plan,
              width: config.width,
              height: config.height,
              decoder: activeDecoder,
              scale: scale,
            );
            index++;
            final next = index < distinct.length ? distinct[index].frame : end;
            await encoder.addFrame(rgba, next - plan.frame);
            final rendered = next - range.start;
            onProgress?.call(
              'render',
              0.85 * rendered / totalFrames,
              rendered,
              totalFrames,
            );
          }
        }
      }

      if (token.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
      await encoder.finish();
      // 混音封装前先结束连续解码并释放帧缓存及渲染目标。
      _renderer.releaseTextures();
      await decoder.dispose();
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
          startSec: range.start / config.fps,
          endSec: range.end / config.fps,
          cancellation: token,
        );
      }

      onProgress?.call('mux', 0.93, totalFrames, totalFrames);
      await outputFile.parent.create(recursive: true);
      final stagedOut = File('${outputFile.path}.part.mp4');
      try {
        await _runner.execute(
          [
            '-y',
            '-i',
            video.path,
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
          [
            '-v',
            'error',
            '-of',
            'json',
            '-show_format',
            '-show_streams',
            stagedOut.path,
          ],
          probe: true,
          cancellation: token,
        );
        final info = MediaInfo.fromProbe(
          jsonDecode(probeJson) as Map<String, dynamic>,
        );
        if (!info.hasVideo ||
            info.width != outW ||
            info.height != outH ||
            (info.frameCount != null && info.frameCount != totalFrames) ||
            (audioFile != null && !info.hasAudio)) {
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
      await _closeRender(decoder, session, tempDir, encoder: encoder);
    }
  }

  Future<void> _closeRender(
    ComposeFrameDecoder? decoder,
    ComposeJsSession session,
    Directory tempDir, {
    ComposeVideoEncoder? encoder,
  }) async {
    _renderer.releaseTextures();
    try {
      await Future.wait([
        if (encoder != null) encoder.dispose(),
        if (decoder != null) decoder.dispose(),
        session.close(),
      ]);
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  }
}
