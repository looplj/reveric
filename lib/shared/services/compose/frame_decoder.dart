// 职责: 按分块高效解码代码合成所需的源视频/图片帧为 ui.Image，并提供有界 LRU 缓存与自动释放。
// 关联文件:
//   lib/shared/services/compose/render_orchestrator.dart
//   lib/shared/services/compose/continuous_decoder.dart
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/production/ffmpeg_runner.dart
// 遵循的 Rules: .agents/rules/file-access.md

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:path/path.dart' as p;

import '../../logger/app_logger.dart';
import '../../models/production/media.dart';
import '../production/ffmpeg_runner.dart';
import 'continuous_decoder.dart';
import 'draw_list.dart';

final _log = AppLogger.forModule('ComposeDecode');

class _StreamCursor {
  _StreamCursor(this.decoder, this.frame);
  final ContinuousDecoder decoder;
  int frame;
  double? time;
}

class _SourceMeta {
  const _SourceMeta({
    required this.file,
    required this.width,
    required this.height,
    required this.isImage,
    required this.fps,
    required this.isCfr,
    required this.durationSec,
    required this.codecName,
    required this.pixFmt,
    this.streamFrames,
  });

  final File file;
  final int width;
  final int height;
  final bool isImage;
  final double fps;
  final bool isCfr;
  final double durationSec;
  final String codecName;
  final String pixFmt;
  final int? streamFrames;
}

const _imageExtensions = <String>{
  '.png',
  '.jpg',
  '.jpeg',
  '.webp',
  '.bmp',
  '.gif',
};

/// 负责在合成单块或抽帧期间，批量/缓存解码源素材帧为 `ui.Image`。
class ComposeFrameDecoder {
  ComposeFrameDecoder({
    required this.runner,
    required this.sources,
    required this.tempDir,
    this.maxCachedImages = 48,
    this.enableIntraProxy = false,
  });

  final FfmpegRunner runner;
  final Map<String, File> sources;
  final Directory tempDir;
  final int maxCachedImages;
  final bool enableIntraProxy;

  final Map<String, _SourceMeta> _meta = {};
  final Map<String, File> _proxies = {};
  final Map<String, double> _previousEnd = {};
  final Map<String, int> _seeks = {};
  final Set<String> _failedStreams = {};
  final _streams = <String, _StreamCursor>{};
  static final _streamLimit = Platform.isIOS ? 2 : 3;
  int _cachedBytes = 0;
  static final _maxBytes =
      (Platform.isAndroid || Platform.isIOS ? 128 : 384) * 1024 * 1024;

  Future<Map<String, dynamic>> sourceMetadata(
    String key,
    MediaCancellation cancellation,
  ) async {
    final meta = await _probeSource(key, cancellation);
    return {
      'width': meta.width,
      'height': meta.height,
      'fps': meta.fps,
      'duration': meta.durationSec,
      'isImage': meta.isImage,
    };
  }

  // LinkedHashMap 按访问顺序维护 LRU，淘汰时立刻 dispose GPU 纹理。
  final LinkedHashMap<String, ui.Image> _cache = LinkedHashMap();
  int _batchSeq = 0;

  String _cacheKey(String sourceKey, double timeSec) =>
      '$sourceKey@${math.max(0.0, timeSec)}';

  ui.Image? getCached(String sourceKey, double timeSec) {
    final key = _cacheKey(
      sourceKey,
      _meta[sourceKey]?.isImage == true ? 0 : timeSec,
    );
    final image = _cache.remove(key);
    if (image != null) {
      _cache[key] = image;
    }
    return image;
  }

  void _putCached(String key, ui.Image image) {
    final existing = _cache.remove(key);
    if (existing != null) {
      _cachedBytes -= existing.width * existing.height * 4;
      if (!identical(existing, image)) {
        existing.dispose();
      }
    }
    _cache[key] = image;
    _cachedBytes += image.width * image.height * 4;
    while (_cache.length > maxCachedImages || _cachedBytes > _maxBytes) {
      final oldestKey = _cache.keys.first;
      final oldest = _cache.remove(oldestKey)!;
      _cachedBytes -= oldest.width * oldest.height * 4;
      oldest.dispose();
    }
  }

  Future<_SourceMeta> _probeSource(
    String sourceKey,
    MediaCancellation cancellation,
  ) async {
    final cached = _meta[sourceKey];
    if (cached != null) {
      return cached;
    }
    final file = sources[sourceKey];
    if (file == null || !await file.exists()) {
      throw ComposeException(
        'source_missing',
        'Compose source "$sourceKey" is not available.',
      );
    }
    final ext = p.extension(file.path).toLowerCase();
    if (_imageExtensions.contains(ext)) {
      // 仅探测头部信息，validate 不申请像素纹理。
      final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
      late final ui.ImageDescriptor descriptor;
      try {
        descriptor = await ui.ImageDescriptor.encoded(buffer);
      } finally {
        buffer.dispose();
      }
      final meta = _SourceMeta(
        file: file,
        width: descriptor.width,
        height: descriptor.height,
        isImage: true,
        fps: 1,
        isCfr: true,
        durationSec: 0,
        codecName: 'image',
        pixFmt: 'rgba',
      );
      _meta[sourceKey] = meta;
      descriptor.dispose();
      return meta;
    }
    final output = await runner.execute(
      [
        '-v',
        'error',
        '-of',
        'json',
        '-show_format',
        '-select_streams',
        'V:0',
        '-read_intervals',
        '%+#1',
        '-show_entries',
        'stream:stream_tags:stream_side_data:frame_side_data=rotation',
        '-show_streams',
        file.path,
      ],
      probe: true,
      cancellation: cancellation,
    );
    final json = jsonDecode(output) as Map<String, dynamic>;
    final info = MediaInfo.fromProbe(json);
    if (!info.hasVideo || info.width == null || info.height == null) {
      throw ComposeException(
        'invalid_media',
        'Compose source "$sourceKey" has no readable video stream.',
      );
    }
    double rFps = info.frameRate ?? 24;
    double avgFps = rFps;
    var codecName = info.videoCodec ?? '';
    var pixFmt = '';
    int? streamFrames;
    var swapAxes = false;
    final streams = json['streams'];
    if (streams is List) {
      for (final s in streams) {
        if (s is Map &&
            s['codec_type'] == 'video' &&
            s['disposition']?['attached_pic'] != 1) {
          rFps = _parseRate(s['r_frame_rate']) ?? rFps;
          avgFps = _parseRate(s['avg_frame_rate']) ?? avgFps;
          if (s['codec_name'] is String) {
            codecName = s['codec_name'] as String;
          }
          if (s['pix_fmt'] is String) {
            pixFmt = s['pix_fmt'] as String;
          }
          // 流式按帧号推进，只有时基、视频轨长度、起点均吻合时才使用。
          // VFR、轨道偏移、旋转和缺少帧数的素材保留原时间戳采样路径。
          final frames = json['frames'] as List?;
          final sideData = [
            ...?s['side_data_list'] as List?,
            if (frames != null && frames.isNotEmpty)
              ...?frames.first['side_data_list'] as List?,
          ];
          final angle =
              sideData
                  .whereType<Map>()
                  .map((item) => item['rotation'])
                  .whereType<num>()
                  .firstOrNull ??
              num.tryParse('${s['tags']?['rotate']}') ??
              0;
          swapAxes = angle.round().abs() % 180 == 90;
          final count = info.frameCount;
          final duration = double.tryParse('${s['duration']}');
          if (count != null &&
              count > 0 &&
              duration != null &&
              _parseRate(s['r_frame_rate']) == avgFps &&
              _parseRate(s['avg_frame_rate']) == avgFps &&
              avgFps > 0 &&
              avgFps <= 120 &&
              (duration * avgFps - count).abs() < 0.01 &&
              double.tryParse('${s['start_time']}') == 0 &&
              double.tryParse('${json['format']?['start_time']}') == 0 &&
              angle == 0 &&
              s['side_data_list'] == null &&
              s['tags']?['rotate'] == null) {
            streamFrames = count;
          }
          break;
        }
      }
    }
    final isCfr = rFps > 0 && avgFps > 0 && (rFps - avgFps).abs() / rFps < 0.02;
    final durationSec = info.duration.inMicroseconds / 1000000.0;
    final meta = _SourceMeta(
      file: file,
      width: swapAxes ? info.height! : info.width!,
      height: swapAxes ? info.width! : info.height!,
      isImage: false,
      fps: avgFps > 0 ? avgFps : 24,
      isCfr: isCfr,
      durationSec: durationSec,
      codecName: codecName,
      pixFmt: pixFmt,
      streamFrames: streamFrames,
    );
    _meta[sourceKey] = meta;
    return meta;
  }

  List<String> _hwAccelArgs() => (Platform.isMacOS || Platform.isIOS)
      ? const ['-hwaccel', 'videotoolbox']
      : const [];

  Future<void> _executeDecode(
    List<String> inputAndOutputArgs,
    MediaCancellation cancellation, {
    bool shortH264 = false,
  }) async {
    // 小批次和单帧 H.264（含帧内代理）避免反复创建 VideoToolbox 会话。
    final hw = shortH264 ? const <String>[] : _hwAccelArgs();
    if (hw.isNotEmpty) {
      try {
        await runner.execute(
          ['-y', ...hw, ...inputAndOutputArgs],
          probe: false,
          cancellation: cancellation,
        );
        return;
      } on MediaException catch (error) {
        if (error.reason == MediaFailure.cancelled) {
          rethrow;
        }
        // 硬件解码不支持该编码/像素格式时回退到软件解码。
      }
    }
    await runner.execute(
      ['-y', ...inputAndOutputArgs],
      probe: false,
      cancellation: cancellation,
    );
  }

  Future<File> _buildIntraProxy(
    File source,
    MediaCancellation cancellation,
  ) async {
    final proxy = File(p.join(tempDir.path, 'intra_proxy_${_batchSeq++}.mp4'));
    if (Platform.isMacOS || Platform.isIOS) {
      try {
        await _executeDecode([
          '-i',
          source.path,
          '-map',
          '0:V:0',
          '-an',
          '-vf',
          'format=yuv420p',
          '-c:v',
          'h264_videotoolbox',
          '-q:v',
          '84',
          '-allow_sw',
          '1',
          '-g',
          '1',
          proxy.path,
        ], cancellation);
        return proxy;
      } on MediaException catch (error) {
        if (error.reason == MediaFailure.cancelled) {
          rethrow;
        }
        // VideoToolbox 硬件编码不可用时平滑回退到 libx264。
      }
    }
    await _executeDecode([
      '-i',
      source.path,
      '-map',
      '0:V:0',
      '-an',
      '-vf',
      'format=yuv420p',
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-crf',
      '12',
      '-g',
      '1',
      '-threads',
      '0',
      proxy.path,
    ], cancellation);
    return proxy;
  }

  /// 将帧计划按实际解码需求分组。后续预取前须先消费当前组，防止 LRU
  /// 淘汰仍在使用的图层，尤其是多路 4K 素材同时出现时。
  Stream<List<ComposeFramePlan>> preparedBatches(
    List<ComposeFramePlan> plans,
    MediaCancellation cancellation,
  ) async* {
    var first = 0;
    var bytes = 0;
    final keys = <String>{};
    for (var i = 0; i < plans.length; i++) {
      if (cancellation.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
      final requests = collectFrameMediaRequests([plans[i]]);
      final sizes = <String, int>{};
      for (final entry in requests.entries) {
        final meta = await _probeSource(entry.key, cancellation);
        final size = meta.width * meta.height * 4;
        for (final t in entry.value) {
          sizes[_cacheKey(entry.key, meta.isImage ? 0 : t)] = size;
        }
      }
      final frameBytes = sizes.values.fold<int>(0, (a, b) => a + b);
      if (sizes.length > maxCachedImages || frameBytes > _maxBytes) {
        throw ComposeException(
          'resource_limit',
          'Frame ${plans[i].frame} requires ${sizes.length} textures ($frameBytes bytes).',
          details: {'frame': plans[i].frame, 'max_texture_bytes': _maxBytes},
        );
      }
      for (final entry in sizes.entries) {
        if (keys.add(entry.key)) {
          bytes += entry.value;
        }
      }
      if (keys.length > maxCachedImages || bytes > _maxBytes) {
        final group = plans.sublist(first, i);
        await preload(collectFrameMediaRequests(group), cancellation);
        yield group;
        first = i;
        keys
          ..clear()
          ..addAll(sizes.keys);
        bytes = frameBytes;
      }
    }
    if (first < plans.length) {
      final group = first == 0 ? plans : plans.sublist(first);
      await preload(collectFrameMediaRequests(group), cancellation);
      yield group;
    }
  }

  /// 预解码一组采样点（典型为单个 12–30 帧块内的去重源时间戳）。
  Future<void> preload(
    Map<String, List<double>> requests,
    MediaCancellation cancellation,
  ) async {
    // 从上一批保留仍在同帧使用的解码器，避免转场两侧反复 seek。
    for (final key in _streams.keys.toList()) {
      if (!requests.containsKey(key)) {
        await _closeStream(key);
      }
    }
    // 批次内已有的纹理全部移到 LRU 末尾，缺失帧入库只会淘汰旧批次。
    for (final entry in requests.entries) {
      for (final time in entry.value) {
        getCached(entry.key, time);
      }
    }
    for (final entry in requests.entries) {
      if (cancellation.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
      final sourceKey = entry.key;
      final meta = await _probeSource(sourceKey, cancellation);
      if (meta.isImage) {
        if (getCached(sourceKey, 0) == null) {
          final bytes = await meta.file.readAsBytes();
          final codec = await ui.instantiateImageCodec(bytes);
          try {
            final frame = await codec.getNextFrame();
            _putCached(_cacheKey(sourceKey, 0), frame.image);
          } finally {
            codec.dispose();
          }
        }
        continue;
      }

      final missing = <double>[];
      for (final rawT in entry.value) {
        if (getCached(sourceKey, rawT) == null) {
          missing.add(rawT);
        }
      }
      if (missing.isEmpty) {
        continue;
      }

      // preparedBatches 已按时间排序，直接调用 preload 的时间序列也要满足相同约束。
      missing.sort();
      if (enableIntraProxy && !_proxies.containsKey(sourceKey)) {
        final first = _clampTime(missing.first, meta.durationSec);
        final last = _clampTime(missing.last, meta.durationSec);
        final previous = _previousEnd[sourceKey];
        _previousEnd[sourceKey] = last;
        // 相邻分块可重复采同一帧。只对实际回跳或大跨度跳剪计数。
        final seek =
            previous != null &&
            (first < previous - 1 / meta.fps || first - previous > 2);
        if (seek) {
          _seeks[sourceKey] = (_seeks[sourceKey] ?? 0) + 1;
          await _closeStream(sourceKey);
        }
        // 多次跳剪的长 GOP 素材才值得预转码，单次短引用不承担整片成本。
        if ((_seeks[sourceKey] ?? 0) >= 2 &&
            meta.durationSec > 0 &&
            meta.durationSec <= 120 &&
            (meta.codecName == 'hevc' ||
                meta.codecName == 'av1' ||
                meta.codecName == 'vp9' ||
                meta.pixFmt.contains('10'))) {
          await _closeStream(sourceKey);
          _proxies[sourceKey] = await _buildIntraProxy(meta.file, cancellation);
        } else if (await _tryContinuous(
          sourceKey,
          meta,
          missing,
          cancellation,
        )) {
          continue;
        }
      }

      // 将缺失时间戳按间隔拆成连续簇（兼容跳剪如 shortRun 的 22->69 跳跃，以及 VFR/CFR 长 GOP），
      // 每簇只起一次 FFmpeg 顺序解帧，彻底避免 HEVC/H.264 逐帧重复 seek。
      final frameBytes = meta.width * meta.height * 4;
      final maxClusterFrames = math.max(
        2,
        math.min(64, (280 * 1024 * 1024) ~/ math.max(1, frameBytes)),
      );
      final clusters = <List<double>>[];
      for (final rawT in missing) {
        final clamped = _clampTime(rawT, meta.durationSec);
        if (clusters.isEmpty) {
          clusters.add([rawT]);
          continue;
        }
        final current = clusters.last;
        final prevT = _clampTime(current.last, meta.durationSec);
        final firstT = _clampTime(current.first, meta.durationSec);
        final gap = clamped - prevT;
        final span = clamped - firstT;
        final estFps = meta.isCfr ? meta.fps : 6.0;
        if (gap <= 0.75 &&
            span <= 15.0 &&
            (span * estFps).ceil() + 2 <= maxClusterFrames) {
          current.add(rawT);
        } else {
          clusters.add([rawT]);
        }
      }

      for (final cluster in clusters) {
        if (cancellation.cancelled) {
          throw const MediaException(MediaFailure.cancelled);
        }
        if (cluster.length >= 2) {
          final double batchFps;
          if (meta.isCfr) {
            batchFps = meta.fps;
          } else {
            var minStep = double.infinity;
            for (var i = 1; i < cluster.length; i++) {
              final step = cluster[i] - cluster[i - 1];
              if (step > 0.01 && step < minStep) {
                minStep = step;
              }
            }
            final inferred = minStep.isFinite
                ? (1.0 / minStep).roundToDouble()
                : 6.0;
            batchFps = inferred.clamp(6.0, 24.0);
          }
          final spanSec =
              _clampTime(cluster.last, meta.durationSec) -
              _clampTime(cluster.first, meta.durationSec);
          final estFrames = (spanSec * batchFps).ceil() + 2;
          if (estFrames <= maxClusterFrames) {
            await _decodeBatch(
              sourceKey,
              meta,
              cluster,
              batchFps: batchFps,
              applyFpsFilter: !meta.isCfr,
              cancellation: cancellation,
            );
            continue;
          }
        }
        for (final rawT in cluster) {
          if (cancellation.cancelled) {
            throw const MediaException(MediaFailure.cancelled);
          }
          final image = await _decodeSingleFrame(
            sourceKey,
            meta,
            _clampTime(rawT, meta.durationSec),
            cancellation,
          );
          _putCached(_cacheKey(sourceKey, rawT), image);
        }
      }
    }
  }

  Future<void> _closeStream(String key) async {
    await _streams.remove(key)?.decoder.close();
  }

  // 半帧边界取较早一帧，避免倍频时相邻源帧交替长短。只在传给 FFmpeg 时舍入秒数。
  int _frameAt(double t, _SourceMeta meta) {
    final frame = (_clampTime(t, meta.durationSec) * meta.fps - 0.5 - 1e-9)
        .ceil();
    final count = meta.streamFrames ?? (meta.durationSec * meta.fps).round();
    return count > 0 ? frame.clamp(0, count - 1) : math.max(0, frame);
  }

  String _seek(int frame, double fps) =>
      (math.max(0.0, frame - 0.25) / fps).toStringAsFixed(6);

  Future<bool> _tryContinuous(
    String key,
    _SourceMeta meta,
    List<double> times,
    MediaCancellation token,
  ) async {
    final count = meta.streamFrames;
    if (count == null ||
        !(Platform.isMacOS || Platform.isIOS) ||
        (meta.codecName != 'hevc' && meta.codecName != 'h264') ||
        _failedStreams.contains(key)) {
      return false;
    }
    final targets = <int, List<double>>{};
    for (final t in times) {
      final frame = _frameAt(t, meta);
      targets.putIfAbsent(frame, () => []).add(t);
    }
    var cursor = _streams[key];
    final first = targets.keys.first;
    final last = targets.keys.last;
    // 不让稀疏抽帧引发长距离顺序读取。一个会话仅保留 FIFO 和本次目标帧。
    if (last - first + 1 > targets.length * 4 ||
        (cursor != null &&
            (first < cursor.frame ||
                (first == cursor.frame &&
                    getCached(key, cursor.time!) == null)))) {
      await _closeStream(key);
      return false;
    }
    if (cursor == null && targets.length < 4) {
      return false;
    }
    try {
      if (cursor == null) {
        // 向前留四分之一帧，避免微秒舍入把精确边界后的首帧跳过。
        if (_streams.length >= _streamLimit) {
          await _closeStream(_streams.keys.first);
        }
        final decoder = await ContinuousDecoder.open([
          if (meta.codecName == 'hevc') ..._hwAccelArgs(),
          if (first > 0) ...['-ss', _seek(first, meta.fps)],
          '-i',
          meta.file.path,
          '-map',
          '0:V:0',
          '-an',
          '-frames:v',
          '${count - first}',
          '-vf',
          'format=rgba',
          '-fps_mode',
          'passthrough',
          '-f',
          'rawvideo',
        ]);
        cursor = _StreamCursor(decoder, first - 1);
      }
      _streams.remove(key);
      _streams[key] = cursor;
      for (final entry in targets.entries) {
        if (token.cancelled) {
          throw const MediaException(MediaFailure.cancelled);
        }
        final ui.Image image;
        if (entry.key == cursor.frame) {
          image = getCached(key, cursor.time!)!.clone();
        } else {
          final rgba = await cursor.decoder.read(
            meta.width * meta.height * 4,
            entry.key - cursor.frame - 1,
            token,
          );
          image = await _rgbaToImage(rgba, meta.width, meta.height);
        }
        for (final (i, t) in entry.value.indexed) {
          final cacheKey = _cacheKey(key, t);
          // 直接调用 preload 时，同一时间键可重复出现，不能替换并释放待克隆的句柄。
          if (i == 0 || !_cache.containsKey(cacheKey)) {
            _putCached(cacheKey, i == 0 ? image : image.clone());
          }
        }
        cursor.time = entry.value.last;
        cursor.frame = entry.key;
      }
      return true;
    } catch (error, trace) {
      await _closeStream(key);
      if (token.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
      _failedStreams.add(key);
      _log.error(
        'Continuous decode failed, retrying batch codec=${meta.codecName}',
        error: error,
        stackTrace: trace,
      );
      return false;
    }
  }

  Future<void> _decodeBatch(
    String sourceKey,
    _SourceMeta meta,
    List<double> requested, {
    required double batchFps,
    required bool applyFpsFilter,
    required MediaCancellation cancellation,
  }) async {
    final startFrame = meta.isCfr
        ? _frameAt(requested.first, meta)
        : math.max(
            0,
            (_clampTime(requested.first, meta.durationSec) * batchFps).floor(),
          );
    final endFrame = meta.isCfr
        ? _frameAt(requested.last, meta)
        : math.max(
            startFrame,
            (_clampTime(requested.last, meta.durationSec) * batchFps).round() +
                1,
          );
    final count = endFrame - startFrame + 1;
    final startSec = startFrame / batchFps;
    final batchFile = File(
      p.join(tempDir.path, 'src_batch_${_batchSeq++}.rgba'),
    );
    final vf = applyFpsFilter
        ? 'fps=${batchFps.toStringAsFixed(3)},format=rgba'
        : 'format=rgba';
    try {
      await _executeDecode(
        [
          '-ss',
          meta.isCfr
              ? _seek(startFrame, batchFps)
              : startSec.toStringAsFixed(6),
          '-i',
          (_proxies[sourceKey] ?? meta.file).path,
          '-map',
          '0:V:0',
          '-an',
          '-frames:v',
          '$count',
          '-vf',
          vf,
          '-f',
          'rawvideo',
          batchFile.path,
        ],
        cancellation,
        shortH264: _proxies.containsKey(sourceKey) || meta.codecName == 'h264',
      );
      final totalBytes = await batchFile.length();
      final frameBytes = meta.width * meta.height * 4;
      final availableFrames = totalBytes ~/ frameBytes;
      if (availableFrames <= 0) {
        throw ComposeException(
          'decode_failed',
          'Decoded zero frames from "$sourceKey".',
        );
      }
      final raf = await batchFile.open();
      try {
        // 同一源帧编号只读盘一次，多个请求时间戳各自持有独立 ui.Image 避免提前 dispose。
        final byFrameIndex = <int, List<double>>{};
        for (final rawT in requested) {
          final clamped = _clampTime(rawT, meta.durationSec);
          final index = meta.isCfr
              ? _frameAt(rawT, meta)
              : (clamped * batchFps).round();
          final idx = (index - startFrame).clamp(0, availableFrames - 1);
          byFrameIndex.putIfAbsent(idx, () => <double>[]).add(rawT);
        }
        for (final entry in byFrameIndex.entries) {
          await raf.setPosition(entry.key * frameBytes);
          final rgba = await raf.read(frameBytes);
          if (rgba.length != frameBytes) {
            throw ComposeException(
              'decode_failed',
              'Incomplete RGBA frame for "$sourceKey" at index ${entry.key}.',
            );
          }
          final image = await _rgbaToImage(rgba, meta.width, meta.height);
          // 同一帧的不同时间键共享底层纹理，各自持有独立的 dispose 句柄。
          for (final rawT in entry.value) {
            _putCached(
              _cacheKey(sourceKey, rawT),
              rawT == entry.value.first ? image : image.clone(),
            );
          }
        }
      } finally {
        await raf.close();
      }
    } finally {
      if (await batchFile.exists()) {
        await batchFile.delete();
      }
    }
  }

  Future<ui.Image> _decodeSingleFrame(
    String sourceKey,
    _SourceMeta meta,
    double timeSec,
    MediaCancellation cancellation,
  ) async {
    final frameFile = File(
      p.join(tempDir.path, 'src_frame_${_batchSeq++}.rgba'),
    );
    try {
      await _executeDecode(
        [
          '-ss',
          meta.isCfr
              ? _seek(_frameAt(timeSec, meta), meta.fps)
              : timeSec.toStringAsFixed(6),
          '-i',
          (_proxies[sourceKey] ?? meta.file).path,
          '-map',
          '0:V:0',
          '-an',
          '-frames:v',
          '1',
          '-vf',
          'format=rgba',
          '-f',
          'rawvideo',
          frameFile.path,
        ],
        cancellation,
        shortH264: _proxies.containsKey(sourceKey) || meta.codecName == 'h264',
      );
      final rgba = await frameFile.readAsBytes();
      final expected = meta.width * meta.height * 4;
      if (rgba.length < expected) {
        throw ComposeException(
          'decode_failed',
          'Incomplete RGBA frame (${rgba.length} < $expected) at ${timeSec.toStringAsFixed(3)}s.',
        );
      }
      final slice = rgba.length == expected
          ? rgba
          : Uint8List.sublistView(rgba, 0, expected);
      return await _rgbaToImage(slice, meta.width, meta.height);
    } finally {
      if (await frameFile.exists()) {
        await frameFile.delete();
      }
    }
  }

  Future<ui.Image> _rgbaToImage(Uint8List rgba, int width, int height) {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      width,
      height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }

  double _clampTime(double t, double durationSec) {
    if (durationSec <= 0) {
      return math.max(0.0, t);
    }
    return t.clamp(0.0, math.max(0.0, durationSec - 0.004));
  }

  static double? _parseRate(Object? value) {
    if (value is! String || !value.contains('/')) {
      return null;
    }
    final parts = value.split('/');
    if (parts.length != 2) {
      return null;
    }
    final num = double.tryParse(parts[0]);
    final den = double.tryParse(parts[1]);
    if (num == null || den == null || den == 0) {
      return null;
    }
    return num / den;
  }

  Future<void> dispose() async {
    for (final image in _cache.values) {
      image.dispose();
    }
    _cache.clear();
    _cachedBytes = 0;
    await Future.wait(_streams.keys.toList().map(_closeStream));
  }
}
