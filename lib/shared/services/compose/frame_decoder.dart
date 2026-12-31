// 职责: 按分块高效解码代码合成所需的源视频/图片帧为 ui.Image，并提供有界 LRU 缓存与自动释放。
// 关联文件:
//   lib/shared/services/compose/texture_source.dart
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

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:fvp/mdk.dart' as mdk;
import 'package:path/path.dart' as p;
import 'package:vector_math/vector_math_64.dart' show Matrix4;

import '../../logger/app_logger.dart';
import '../../models/production/media.dart';
import '../production/ffmpeg_runner.dart';
import '../production/runtime.dart';
import 'continuous_decoder.dart';
import 'draw_list.dart';

part 'texture_source.dart';

final _log = AppLogger.forModule('ComposeDecode');

class _StreamCursor {
  _StreamCursor(this.decoder, this.frame, this.size);
  final (int, int) size;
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
    this.textureEligible = false,
    this.bt709 = false,
    this.fullRange = false,
    this.rotation = 0,
    this.tenBit = false,
    this.vfr = false,
    this.videoDuration,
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
  final bool textureEligible;
  final bool bt709;
  final bool fullRange;
  final int rotation;
  final bool tenBit;
  final bool vfr;
  final double? videoDuration;

  bool get swapAxes => rotation % 180 != 0;

  // srcRect 在原素材坐标系中。不能把恰好等于输出尺寸的局部裁剪当成整帧。
  bool fullOpaqueFrame(ui.Rect? crop) =>
      textureEligible &&
      (crop == null ||
          crop == ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()));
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
    this.enableTextures = true,
  });

  final FfmpegRunner runner;
  final Map<String, File> sources;
  final Directory tempDir;
  final int maxCachedImages;
  final bool enableIntraProxy;
  final bool enableTextures;
  final _textures = <String, _TextureSource>{};
  final _unsupportedTextures = <String>{};
  final _unsupportedNV12 = <(String, int, int)>{};
  final _timings = <(int, int), _TextureTimings>{};

  @visibleForTesting
  Map<String, int> textureTimings(int width, int height) => Map.unmodifiable(
    _timings[(width, height)]?.values ?? const <String, int>{},
  );

  int _textureFrames = 0;
  int _decodeUs = 0;
  int _overlapUs = 0;
  int _preloadBatches = 0;
  int get textureFrames => _textureFrames;
  int get activeTextures => _textures.length + (_standby == null ? 0 : 1);
  ({String key, _TextureSource source})? _standby;

  final Map<String, _SourceMeta> _meta = {};
  final Map<String, File> _proxies = {};
  final Map<String, double> _previousEnd = {};
  final Map<String, int> _seeks = {};
  final Set<String> _failedStreams = {};
  final _streams = <String, _StreamCursor>{};
  static final _streamLimit = Platform.isIOS || Platform.isAndroid ? 2 : 3;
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

  /// 返回无裁剪、不带透明通道的视频帧。它可能已经降采样，调用方还须校验输出尺寸。
  ui.Image? getOpaqueVideo(String sourceKey, double timeSec, {ui.Rect? crop}) {
    final meta = _meta[sourceKey];
    // 原生纹理白名单限于无 alpha 的 H.264 / HEVC YUV 4:2:0。图片和其他
    // 格式即使被脚本用 drawVideo 引用，也需要正常绘制以保留背景混合。
    if (meta == null || !meta.fullOpaqueFrame(crop)) {
      return null;
    }
    return getCached(sourceKey, timeSec);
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
    var textureEligible = false;
    var bt709 = false;
    var fullRange = false;
    var rotation = 0;
    var tenBit = false;
    var vfr = false;
    double? videoDuration;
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
          rotation = angle.round() % 360;
          final count = info.frameCount;
          final duration = double.tryParse('${s['duration']}');
          if (duration != null && duration > 0) {
            videoDuration = duration;
          }
          final aligned =
              double.tryParse('${s['start_time']}') == 0 &&
              double.tryParse('${json['format']?['start_time']}') == 0;
          // 只有帧数、时长和帧率严格吻合时才按帧号推进。其他原生通道按源 PTS 选帧。
          vfr =
              count == null ||
              count <= 0 ||
              duration == null ||
              _parseRate(s['r_frame_rate']) != avgFps ||
              _parseRate(s['avg_frame_rate']) != avgFps ||
              (duration * avgFps - count).abs() >= 0.01;
          if (aligned && avgFps > 0 && avgFps <= 120) {
            if (!vfr &&
                angle == 0 &&
                s['side_data_list'] == null &&
                s['tags']?['rotate'] == null) {
              streamFrames = count;
            }
            tenBit =
                codecName == 'hevc' &&
                const {'yuv420p10le', 'p010le'}.contains(pixFmt);
            final matrix = s['color_space'];
            bt709 = matrix == 'bt709';
            fullRange =
                s['color_range'] == 'pc' ||
                (pixFmt == 'yuvj420p' && s['color_range'] != 'tv');
            textureEligible =
                (codecName == 'h264' || codecName == 'hevc') &&
                (pixFmt == 'yuv420p' || pixFmt == 'yuvj420p' || tenBit) &&
                angle % 90 == 0 &&
                // Linux FVP 用帧号验证 seek 后的时间戳，仅处理原有的 CFR 8 位输入。
                (!Platform.isLinux || (streamFrames != null && !tenBit)) &&
                s['color_primaries'] != 'bt2020' &&
                // 部分 YUV420 素材误标为 RGB，原生通道与 FFmpeg 一致，按 BT.601 转换。
                (const {
                      null,
                      'unknown',
                      'bt709',
                      'smpte170m',
                      'bt470bg',
                    }.contains(matrix) ||
                    (matrix == 'gbr' &&
                        pixFmt == 'yuv420p' &&
                        !Platform.isLinux)) &&
                !const {
                  'smpte2084',
                  'arib-std-b67',
                }.contains(s['color_transfer']) &&
                const {'.mp4', '.mov', '.m4v'}.contains(ext);
          }
          break;
        }
      }
    }
    final isCfr = rFps > 0 && avgFps > 0 && (rFps - avgFps).abs() / rFps < 0.02;
    final durationSec = info.duration.inMicroseconds / 1000000.0;
    final swapAxes = rotation % 180 == 90;
    final meta = _SourceMeta(
      file: file,
      rotation: rotation,
      tenBit: tenBit,
      vfr: vfr,
      videoDuration: videoDuration,
      width: swapAxes ? info.height! : info.width!,
      height: swapAxes ? info.width! : info.height!,
      isImage: false,
      fps: avgFps > 0 ? avgFps : 24,
      isCfr: isCfr,
      durationSec: durationSec,
      codecName: codecName,
      pixFmt: pixFmt,
      streamFrames: streamFrames,
      textureEligible: textureEligible,
      bt709: bt709,
      fullRange: fullRange,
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

  /// 脚本的裁剪坐标始终是旋转后的原始像素，纹理可以在进入缓存前缩小。
  ui.Rect sourceRect(String source, ui.Rect rect, ui.Image image) {
    final meta = _meta[source];
    if (meta == null ||
        (meta.width == image.width && meta.height == image.height)) {
      return rect;
    }
    // 整帧直接映射到纹理边界，避免除法再乘回原尺寸导致整帧判断失效。
    if (rect ==
        ui.Rect.fromLTWH(0, 0, meta.width.toDouble(), meta.height.toDouble())) {
      return ui.Rect.fromLTWH(
        0,
        0,
        image.width.toDouble(),
        image.height.toDouble(),
      );
    }
    final sx = image.width / meta.width, sy = image.height / meta.height;
    return ui.Rect.fromLTRB(
      rect.left * sx,
      rect.top * sy,
      rect.right * sx,
      rect.bottom * sy,
    );
  }

  // 同一批只保留一个采样尺寸，按最大的引用计算，防止第二次裁剪放大过度。
  // 遇到透视、错切或自定义程序时保留原始像素，避免猜测着色器内部的取样范围。
  Map<String, (int, int)> _textureSizes(
    List<ComposeFramePlan> plans,
    double scale,
  ) {
    final factors = <String, double>{};
    for (final plan in plans) {
      var zoom = scale;
      final history = <double>[];
      for (final op in plan.ops) {
        switch (op['op']) {
          case 'save':
          case 'saveLayer':
            history.add(zoom);
          case 'restore':
            if (history.isNotEmpty) {
              zoom = history.removeLast();
            }
          case 'scale':
            final x = op['sx'] is num ? (op['sx'] as num).abs() : 1;
            final y = op['sy'] is num ? (op['sy'] as num).abs() : x;
            zoom *= math.max(x, y);
          case 'transform':
          case 'skew':
            zoom = double.infinity;
          case 'drawVideo':
          case 'drawImage':
          case 'drawAtlas':
            final key = op['source'];
            final meta = _meta[key];
            if (key is! String || meta == null || meta.isImage) {
              continue;
            }
            var factor = 1.0;
            final dst = op['dstRect'];
            final src = op['srcRect'] ?? [0, 0, meta.width, meta.height];
            if ((dst, src) case (
              [_, _, final num dw, final num dh],
              [_, _, final num sw, final num sh],
            ) when dw > 0 && dh > 0 && sw > 0 && sh > 0) {
              if (op['op'] == 'drawVideo' &&
                  plan.programs.isEmpty &&
                  zoom.isFinite) {
                factor = zoom * math.max(dw / sw, dh / sh);
              }
            }
            factors[key] = math.max(factors[key] ?? 0, factor);
        }
      }
    }
    final sizes = <String, (int, int)>{};
    for (final MapEntry(key: key, value: factor) in factors.entries) {
      if (factor > 0 && factor < 1) {
        final meta = _meta[key]!;
        sizes[key] = (
          (meta.width * factor).ceil(),
          (meta.height * factor).ceil(),
        );
      }
    }
    return sizes;
  }

  // Windows 的共享纹理逐帧同步。一次等齐六张 4K 快照会把显示首帧的等待
  // 放大到整个批次。FFmpeg 文件取帧仍需成批提交，避免每帧重启一次解码。
  bool needsPreviewBatch(ComposeFramePlan plan) {
    if (!Platform.isWindows || !enableTextures) {
      return true;
    }
    for (final key in collectFrameMediaRequests([plan]).keys) {
      final meta = _meta[key];
      if (_unsupportedTextures.contains(key) ||
          (meta != null && !meta.isImage && !meta.textureEligible)) {
        return true;
      }
    }
    return false;
  }

  /// 将帧计划按实际解码需求分组。后续预取前须先消费当前组，防止 LRU
  /// 淘汰仍在使用的图层，尤其是多路 4K 素材同时出现时。
  Stream<List<ComposeFramePlan>> preparedBatches(
    List<ComposeFramePlan> plans,
    MediaCancellation cancellation, {
    double scale = 1,
  }) async* {
    await for (final (group, requests) in _planBatches(plans, cancellation)) {
      await _preload(
        _mergeRequests(requests),
        cancellation,
        _textureSizes(group, scale),
      );
      yield group;
    }
  }

  /// 导出时让单路连续视频提前取一帧。整批沿用同一采样尺寸，当前帧和下一帧
  /// 已同时计入缓存预算，取下一帧不会驱逐或以更大的纹理替换正在绘制的图像。
  Future<void> encodeBatches(
    List<ComposeFramePlan> plans,
    MediaCancellation cancellation, {
    required double scale,
    required int end,
    required Future<void> Function(ComposeFramePlan plan, int repeat) encode,
  }) async {
    var index = 0;
    Future<void> draw(int count) async {
      for (var i = 0; i < count; i++) {
        if (cancellation.cancelled) {
          throw const MediaException(MediaFailure.cancelled);
        }
        final plan = plans[index++];
        final next = index < plans.length ? plans[index].frame : end;
        await encode(plan, next - plan.frame);
      }
    }

    await for (final (group, samples) in _planBatches(plans, cancellation)) {
      final sizes = _textureSizes(group, scale);
      final requests = _mergeRequests(samples);
      final slices = _sequentialSamples(samples, requests);
      if (slices == null) {
        await _preload(requests, cancellation, sizes);
        await draw(group.length);
        continue;
      }
      final key = requests.keys.single;
      var first = 0;
      Future<void> load(int from, int to) => _preload(
        to == from + 1
            ? samples[from]
            : _mergeRequests(samples.getRange(from, to)),
        cancellation,
        sizes,
      );
      await load(0, slices.first);
      for (var i = 1; i < slices.length; i++) {
        final split = slices[i - 1];
        // 硬件会话若中途关闭，余下的请求仍应由 FFmpeg 整批处理。
        if (!_textures.containsKey(key)) {
          await draw(split - first);
          await load(split, group.length);
          first = split;
          break;
        }
        // 任一端抛错也必须等另一端结束，才能让外层释放缓存和编码器。
        // 先完成的一端停止计时，记录两条异步操作重叠的时间。
        final overlap = Stopwatch()..start();
        await Future.wait([
          load(split, slices[i]).whenComplete(overlap.stop),
          draw(split - first).whenComplete(overlap.stop),
        ]);
        _overlapUs += overlap.elapsedMicroseconds;
        first = split;
      }
      await draw(group.length - first);
    }
  }

  // 只拆已经成功打开原生纹理的单源顺播批次。多路、逆序和软件解码保持
  // 原本的排序与批量读取。倍帧时让同一源帧的多个时间戳共享一次取样。
  List<int>? _sequentialSamples(
    List<Map<String, List<double>>> samples,
    Map<String, List<double>> requests,
  ) {
    if (requests.length != 1 || samples.length < 2) {
      return null;
    }
    final key = requests.keys.single;
    final texture = _textures[key];
    if (texture == null) {
      return null;
    }
    final ends = <int>[];
    int? previous;
    for (final (i, sample) in samples.indexed) {
      final times = sample[key];
      if (times == null || times.length != 1) {
        return null;
      }
      final position = _texturePosition(times.single, texture.meta);
      if (previous != null && position != previous) {
        if (position < previous) {
          return null;
        }
        ends.add(i);
      }
      previous = position;
    }
    return ends.isEmpty ? null : (ends..add(samples.length));
  }

  Map<String, List<double>> _mergeRequests(
    Iterable<Map<String, List<double>>> samples,
  ) {
    final bySource = <String, Set<double>>{};
    for (final sample in samples) {
      for (final entry in sample.entries) {
        (bySource[entry.key] ??= {}).addAll(entry.value);
      }
    }
    return {
      for (final entry in bySource.entries)
        entry.key: entry.value.toList()..sort(),
    };
  }

  Stream<(List<ComposeFramePlan>, List<Map<String, List<double>>>)>
  _planBatches(
    List<ComposeFramePlan> plans,
    MediaCancellation cancellation,
  ) async* {
    var first = 0;
    var samples = <Map<String, List<double>>>[];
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
        // 预算仍按原始尺寸预留。已有较大的裁剪缓存可以复用，未缩放的图层也不能被逐出。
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
        yield (plans.sublist(first, i), samples);
        samples = [];
        first = i;
        keys
          ..clear()
          ..addAll(sizes.keys);
        bytes = frameBytes;
      }
      samples.add(requests);
    }
    if (first < plans.length) {
      yield (first == 0 ? plans : plans.sublist(first), samples);
    }
  }

  /// 预解码一组采样点（典型为单个 12–30 帧块内的去重源时间戳）。
  Future<void> preload(
    Map<String, List<double>> requests,
    MediaCancellation cancellation,
  ) => _preload(requests, cancellation, const {});

  Future<void> _preload(
    Map<String, List<double>> requests,
    MediaCancellation cancellation,
    Map<String, (int, int)> textureSizes,
  ) async {
    // 只计入实际预取，导出时与绘制重叠的部分另计 overlapUs。
    final watch = Stopwatch()..start();
    try {
      await _loadRequests(requests, cancellation, textureSizes);
    } finally {
      _decodeUs += watch.elapsedMicroseconds;
      _preloadBatches++;
    }
  }

  Future<void> _loadRequests(
    Map<String, List<double>> requests,
    MediaCancellation cancellation,
    Map<String, (int, int)> textureSizes,
  ) async {
    // 从上一批保留仍在同帧使用的解码器，避免转场两侧反复 seek。
    for (final key in {..._streams.keys, ..._textures.keys}) {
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
      final size = textureSizes[sourceKey] ?? (meta.width, meta.height);
      for (final rawT in entry.value) {
        final cached = getCached(sourceKey, rawT);
        if (cached == null ||
            cached.width < size.$1 ||
            cached.height < size.$2) {
          missing.add(rawT);
        }
      }
      if (missing.isEmpty) {
        continue;
      }

      // preparedBatches 已按时间排序，直接调用 preload 的时间序列也要满足相同约束。
      missing.sort();
      if (enableTextures &&
          meta.textureEligible &&
          ui.PlatformDispatcher.instance.engineId != null &&
          !_unsupportedTextures.contains(sourceKey) &&
          await _loadTextures(sourceKey, meta, missing, size, cancellation)) {
        continue;
      }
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
          size,
          cancellation,
        )) {
          continue;
        }
      }

      // 将缺失时间戳按间隔拆成连续簇（兼容跳剪如 shortRun 的 22->69 跳跃，以及 VFR/CFR 长 GOP），
      // 每簇只起一次 FFmpeg 顺序解帧，彻底避免 HEVC/H.264 逐帧重复 seek。
      final frameBytes = size.$1 * size.$2 * 4;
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
              size,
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
            size,
            _clampTime(rawT, meta.durationSec),
            cancellation,
          );
          _putCached(_cacheKey(sourceKey, rawT), image);
        }
      }
    }
  }

  Future<_TextureSource> _openTexture(_SourceMeta meta) async {
    final size = (meta.width, meta.height);
    final timings = _timings.putIfAbsent(size, _TextureTimings.new);
    final watch = Stopwatch()..start();
    try {
      return await _TextureSource.open(meta, timings);
    } finally {
      timings.record('open', watch);
    }
  }

  /// 预览期间允许一个候播源独立完成首帧定位。调用方在该源进入正式批次前等待准备结束。
  Future<void> primeTexture(
    String key,
    double time,
    MediaCancellation token,
  ) async {
    if (!enableTextures ||
        ui.PlatformDispatcher.instance.engineId == null ||
        _unsupportedTextures.contains(key) ||
        token.cancelled ||
        _textures.length >= _streamLimit) {
      return;
    }
    await _discardStandby();
    final meta = await _probeSource(key, token);
    if (!meta.textureEligible || token.cancelled) {
      return;
    }
    final source = await _openTexture(meta);
    try {
      if (!token.cancelled) {
        await source.prime(_texturePosition(time, meta));
      }
      if (!token.cancelled && _textures.length < _streamLimit) {
        _standby = (key: key, source: source);
      }
    } finally {
      if (!identical(_standby?.source, source)) {
        await source.close();
      }
    }
  }

  Future<void> _discardStandby() async {
    final previous = _standby;
    _standby = null;
    await previous?.source.close();
  }

  /// 在切点才替换同一文件的旧会话，避免候播定位干扰前一镜头的尾帧。
  Future<void> activatePrimedTexture() async {
    final next = _standby;
    if (next == null) {
      return;
    }
    _standby = null;
    final previous = _textures.remove(next.key);
    _textures[next.key] = next.source;
    await previous?.close();
  }

  /// 只探测规格。编码器取得空闲槽后才读取 NV12，Windows 写入编码缓冲，
  /// Apple 保留 CVPixelBuffer。两条路径都使用原有的帧号和 VFR 时间戳。
  Future<Future<bool> Function(int)?> prepareNativeNV12(
    String key,
    double timeSec,
    ui.Rect? crop,
    (int, int) size,
    MediaCancellation token,
  ) async {
    final mode = (key, size.$1, size.$2);
    if (!(Platform.isWindows || Platform.isMacOS || Platform.isIOS) ||
        !enableTextures ||
        ui.PlatformDispatcher.instance.engineId == null ||
        _unsupportedTextures.contains(key) ||
        _unsupportedNV12.contains(mode)) {
      return null;
    }
    final meta = _meta[key] ?? await _probeSource(key, token);
    if (!meta.fullOpaqueFrame(crop) ||
        meta.tenBit ||
        meta.rotation != 0 ||
        // 目标是独立的编码表面，允许整帧放大。输入和输出分别检查尺寸预算。
        size.$1 * size.$2 * 4 > _maxBytes ||
        meta.width * meta.height * 4 > _maxBytes ||
        maxCachedImages < 1) {
      return null;
    }
    final position = _texturePosition(timeSec, meta);
    return (bufferToken) async {
      // 前面的合成批次可能刚回退到软件解码。仅在切源时回收无关的会话和
      // 大尺寸表面，保留当前素材的游标，顺播期间不再逐帧遍历会话。
      if (_unsupportedTextures.contains(key)) {
        return false;
      }
      if (_streams.isNotEmpty ||
          _textures.length > 1 ||
          !_textures.containsKey(key)) {
        for (final other in {..._streams.keys, ..._textures.keys}) {
          if (other != key) {
            await _closeStream(other);
          }
        }
      }
      return _useTexture(key, meta, size, token, (source) async {
        final success = await (source as _ChannelTexture).readNativeFrame(
          position,
          bufferToken,
        );
        if (token.cancelled) {
          throw const MediaException(MediaFailure.cancelled);
        }
        if (!success) {
          _unsupportedNV12.add(mode);
          _log.warning(
            'Native NV12 unavailable for ${meta.width}x${meta.height} to ${size.$1}x${size.$2}, using Compose.',
          );
        }
        return success;
      });
    };
  }

  Future<bool> _loadTextures(
    String key,
    _SourceMeta meta,
    List<double> times,
    (int, int) size,
    MediaCancellation token,
  ) => _useTexture(key, meta, size, token, (source) async {
    final targets = <int, Set<double>>{};
    for (final time in times) {
      (targets[_texturePosition(time, meta)] ??= {}).add(time);
    }
    for (final entry in targets.entries) {
      if (token.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
      final image = await source.read(entry.key);
      if (token.cancelled) {
        image.dispose();
        throw const MediaException(MediaFailure.cancelled);
      }
      _textureFrames++;
      for (final (i, time) in entry.value.indexed) {
        _putCached(_cacheKey(key, time), i == 0 ? image : image.clone());
      }
    }
    return true;
  });

  // 原生直出和快照共用解码游标、会话上限及失败处理。编码错误由调用方处理。
  Future<bool> _useTexture(
    String key,
    _SourceMeta meta,
    (int, int) size,
    MediaCancellation token,
    Future<bool> Function(_TextureSource source) read,
  ) async {
    try {
      var source = _textures.remove(key);
      if (source == null && activeTextures >= _streamLimit) {
        await _discardStandby();
      }
      if (source == null) {
        if (_textures.length >= _streamLimit) {
          await _closeStream(_textures.keys.first);
        }
        source = await _openTexture(meta);
      }
      _textures[key] = source;
      source.target = size;
      if (token.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
      return await read(source);
    } catch (error, trace) {
      await _closeStream(key);
      if (token.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
      // 只有明确的能力限制才对该源停用纹理。会话资源紧张时下一批重新尝试。
      if (error is PlatformException &&
          error.code == 'video_texture_unsupported') {
        _unsupportedTextures.add(key);
      } else if (error is! PlatformException ||
          error.code != 'video_texture_busy') {
        _log.error(
          'Texture decode failed on ${Platform.operatingSystem} for ${meta.codecName} ${meta.width}x${meta.height}',
          error: error,
          stackTrace: trace,
        );
        rethrow;
      }
      _log.error(
        'Texture decode unavailable on ${Platform.operatingSystem}, using FFmpeg for ${meta.codecName} ${meta.width}x${meta.height}',
        error: error,
        stackTrace: trace,
      );
      return false;
    }
  }

  Future<void> _closeStream(String key) async {
    await _textures.remove(key)?.close();
    await _streams.remove(key)?.decoder.close();
  }

  int _texturePosition(double t, _SourceMeta meta) {
    // 有些容器末尾有较长的音轨。必须停留在视频轨道的最后一个可展示样本。
    final duration = meta.videoDuration ?? meta.durationSec;
    return meta.vfr
        ? (_clampTime(t, duration) * 1000000).round()
        : _frameAt(t, meta);
  }

  // 半帧边界取较早一帧，避免倍频时相邻源帧交替长短。只在传给 FFmpeg 时舍入秒数。
  int _frameAt(double t, _SourceMeta meta) {
    final duration = meta.videoDuration ?? meta.durationSec;
    final frame = (_clampTime(t, duration) * meta.fps - 0.5 - 1e-9).ceil();
    final count = meta.streamFrames ?? (duration * meta.fps).round();
    return count > 0 ? frame.clamp(0, count - 1) : math.max(0, frame);
  }

  String _seek(int frame, double fps) =>
      (math.max(0.0, frame - 0.25) / fps).toStringAsFixed(6);

  // 在写入临时文件或 FIFO 前缩小画面，避免把整张 5K RGBA 送回 Dart 再缩放。
  String _rgbaFilter(_SourceMeta meta, (int, int) size) =>
      size == (meta.width, meta.height)
      ? 'format=rgba'
      : 'scale=${size.$1}:${size.$2}:flags=lanczos,format=rgba';

  Future<bool> _tryContinuous(
    String key,
    _SourceMeta meta,
    List<double> times,
    (int, int) size,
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
    // FIFO 没有帧头。尺寸变化后必须重新建流，否则旧步长会导致后续帧全部错位。
    if (cursor != null && cursor.size != size) {
      await _closeStream(key);
      cursor = null;
    }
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
          _rgbaFilter(meta, size),
          '-fps_mode',
          'passthrough',
          '-f',
          'rawvideo',
        ]);
        cursor = _StreamCursor(decoder, first - 1, size);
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
            size.$1 * size.$2 * 4,
            entry.key - cursor.frame - 1,
            token,
          );
          image = await _rgbaToImage(rgba, size.$1, size.$2);
        }
        for (final (i, t) in entry.value.indexed) {
          final cacheKey = _cacheKey(key, t);
          // 直接调用 preload 时，同一时间键可重复出现，不能替换并释放待克隆的句柄。
          final cached = _cache[cacheKey];
          if (i == 0 ||
              cached == null ||
              cached.width < size.$1 ||
              cached.height < size.$2) {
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
    List<double> requested,
    (int, int) size, {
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
    final pixels = _rgbaFilter(meta, size);
    final vf = applyFpsFilter
        ? 'fps=${batchFps.toStringAsFixed(3)},$pixels'
        : pixels;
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
      final frameBytes = size.$1 * size.$2 * 4;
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
          final image = await _rgbaToImage(rgba, size.$1, size.$2);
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
    (int, int) size,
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
          _rgbaFilter(meta, size),
          '-f',
          'rawvideo',
          frameFile.path,
        ],
        cancellation,
        shortH264: _proxies.containsKey(sourceKey) || meta.codecName == 'h264',
      );
      final rgba = await frameFile.readAsBytes();
      final expected = size.$1 * size.$2 * 4;
      if (rgba.length < expected) {
        throw ComposeException(
          'decode_failed',
          'Incomplete RGBA frame (${rgba.length} < $expected) at ${timeSec.toStringAsFixed(3)}s.',
        );
      }
      final slice = rgba.length == expected
          ? rgba
          : Uint8List.sublistView(rgba, 0, expected);
      return await _rgbaToImage(slice, size.$1, size.$2);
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
    if (_preloadBatches > 0) {
      _log.info(
        'platform=${Platform.operatingSystem} decodeUs=$_decodeUs overlapUs=$_overlapUs '
        'batches=$_preloadBatches textureFrames=$_textureFrames '
        'unsupportedSources=${_unsupportedTextures.length}',
      );
    }
    for (final image in _cache.values) {
      image.dispose();
    }
    _cache.clear();
    _cachedBytes = 0;
    await Future.wait([
      _discardStandby(),
      ...{..._streams.keys, ..._textures.keys}.map(_closeStream),
    ]);
    // 等最后一个会话归还原生统计。预热与关闭也计入各阶段，可能在 decodeUs 区间之外。
    for (final entry in _timings.entries) {
      final (width, height) = entry.key;
      final fields = entry.value.values.entries.map(
        (e) => '${e.key}=${e.value}',
      );
      _log.info(
        'platform=${Platform.operatingSystem} sourceSize=${width}x$height ${fields.join(' ')}',
      );
    }
  }
}
